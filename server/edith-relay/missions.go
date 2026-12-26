package main

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"
)

const jobsPath = "/v1/edith/missions"

var install = regexp.MustCompile("^openvision:glasses:[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$")

func (a *relay) session(r *http.Request) string {
	id := r.Header.Get("X-Hermes-Session-Key")
	if !install.MatchString(id) {
		return ""
	}
	mac := hmac.New(sha256.New, []byte(a.mobile))
	mac.Write([]byte(id))
	return "edith:" + hex.EncodeToString(mac.Sum(nil)[:16])
}

type mission struct {
	ID      string `json:"id"`
	Status  string `json:"status"`
	Result  string `json:"result"`
	owner   string
	expires time.Time
	cancel  context.CancelFunc
}

func (a *relay) missions(w http.ResponseWriter, r *http.Request) {
	owner := a.session(r)
	if owner == "" {
		fail(w, 400)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	if r.RequestURI == jobsPath && r.Method == "POST" {
		if strings.TrimSpace(strings.Split(r.Header.Get("Content-Type"), ";")[0]) != "application/json" {
			fail(w, 415)
			return
		}
		var input struct {
			Prompt string `json:"prompt"`
		}
		d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16384))
		d.DisallowUnknownFields()
		if d.Decode(&input) != nil || d.Decode(new(any)) != io.EOF || strings.TrimSpace(input.Prompt) == "" || len(input.Prompt) > 8000 {
			fail(w, 400)
			return
		}
		raw, _ := json.Marshal(map[string]any{"model": "hermes-r318", "messages": []any{map[string]string{"role": "user", "content": input.Prompt}}})
		body, ok := compose(raw, true)
		if !ok {
			fail(w, 400)
			return
		}
		var key [16]byte
		if _, err := rand.Read(key[:]); err != nil {
			fail(w, 500)
			return
		}
		id := hex.EncodeToString(key[:])
		a.mu.Lock()
		if a.jobs == nil {
			a.jobs = map[string]*mission{}
			a.workers = make(chan struct{}, 2)
		}
		if len(a.jobs) >= 24 || time.Since(a.last) < 2*time.Second {
			a.mu.Unlock()
			fail(w, 429)
			return
		}
		a.last = time.Now()
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
		m := &mission{ID: id, Status: "queued", owner: owner, expires: time.Now().Add(2 * time.Hour), cancel: cancel}
		a.jobs[id] = m
		snapshot := *m
		a.mu.Unlock()
		time.AfterFunc(2*time.Hour, func() { a.mu.Lock(); defer a.mu.Unlock(); delete(a.jobs, id) })
		go a.run(ctx, m, body)
		w.WriteHeader(202)
		json.NewEncoder(w).Encode(snapshot)
		return
	}
	if !strings.HasPrefix(r.RequestURI, jobsPath+"/") {
		fail(w, 404)
		return
	}
	id := strings.TrimPrefix(r.RequestURI, jobsPath+"/")
	a.mu.Lock()
	m := a.jobs[id]
	if m == nil || m.owner != owner || time.Now().After(m.expires) {
		a.mu.Unlock()
		fail(w, 404)
		return
	}
	snapshot := *m
	if r.Method == "DELETE" {
		m.cancel()
		delete(a.jobs, id)
	}
	a.mu.Unlock()
	switch r.Method {
	case "GET":
		json.NewEncoder(w).Encode(snapshot)
	case "DELETE":
		w.WriteHeader(204)
	default:
		fail(w, 405)
	}
}
func (a *relay) run(ctx context.Context, m *mission, body []byte) {
	defer m.cancel()
	select {
	case <-ctx.Done():
		a.mu.Lock()
		m.Status = "failed"
		a.mu.Unlock()
		return
	case a.workers <- struct{}{}:
		defer func() { <-a.workers }()
	}
	if ctx.Err() != nil {
		a.mu.Lock()
		m.Status = "failed"
		a.mu.Unlock()
		return
	}
	a.mu.Lock()
	m.Status = "running"
	a.mu.Unlock()
	result, ok := a.ask(ctx, body, m.owner+":"+m.ID, true)
	a.mu.Lock()
	defer a.mu.Unlock()
	if ok {
		m.Status = "done"
		m.Result = result
	} else {
		m.Status = "failed"
	}
}
