package main

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestMissions(t *testing.T) {
	server := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasPrefix(r.Header.Get("X-Hermes-Session-Key"), "edith:") || r.URL.Path != chatPath {
			t.Error("bad routing")
		}
		io.WriteString(w, `{"choices":[{"message":{"content":"OK"}}]}`)
	})
	a := &relay{base: "http://localhost", mobile: "TEST", upstream: "INTERNAL", busy: make(chan struct{}, 1), client: &http.Client{Transport: fakeTransport{server}}}
	call := func(method, path, id, body string, want int) mission {
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer TEST")
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-Hermes-Session-Key", "openvision:glasses:00000000-0000-0000-0000-00000000000"+id)
		w := httptest.NewRecorder()
		a.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%s %d", method, w.Code)
		}
		var m mission
		json.Unmarshal(w.Body.Bytes(), &m)
		return m
	}
	call("POST", jobsPath, "0", `{"prompt":"test","tools":[]}`, 400)
	m := call("POST", jobsPath, "0", `{"prompt":"test"}`, 202)
	path := jobsPath + "/" + m.ID
	call("GET", path, "1", "", 404)
	for i := 0; i < 100 && m.Status != "done"; i++ {
		time.Sleep(time.Millisecond)
		m = call("GET", path, "0", "", 200)
	}
	if m.Result != "OK" {
		t.Fatal(m)
	}
	call("DELETE", path, "0", "", 204)
	call("GET", path, "0", "", 404)
}

func TestCancelInFlight(t *testing.T) {
	started, ended := make(chan struct{}), make(chan struct{})
	server := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		close(started)
		select {
		case <-r.Context().Done():
		case <-time.After(2 * time.Second):
			t.Error("not cancelled")
		}
		close(ended)
	})
	a := &relay{base: "http://localhost", mobile: "TEST", upstream: "INTERNAL", client: &http.Client{Transport: fakeTransport{server}}, workers: make(chan struct{}, 2)}
	req := httptest.NewRequest("DELETE", jobsPath+"/example", nil)
	req.Header.Set("Authorization", "Bearer TEST")
	req.Header.Set("X-Hermes-Session-Key", "openvision:glasses:00000000-0000-0000-0000-000000000000")
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	m := &mission{ID: "example", owner: a.session(req), expires: time.Now().Add(time.Hour), cancel: cancel}
	a.jobs = map[string]*mission{"example": m}
	go a.run(ctx, m, []byte("{}"))
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("no worker")
	}
	w := httptest.NewRecorder()
	a.ServeHTTP(w, req)
	if w.Code != 204 {
		t.Fatal(w.Code)
	}
	select {
	case <-ended:
	case <-time.After(time.Second):
		t.Fatal("cancel timeout")
	}
}
func TestResumeAfterPhoneDisconnect(t *testing.T) {
	a := &relay{mobile: "TEST"}
	req := httptest.NewRequest("GET", jobsPath+"/example", nil)
	req.Header.Set("Authorization", "Bearer TEST")
	req.Header.Set("X-Hermes-Session-Key", "openvision:glasses:00000000-0000-0000-0000-000000000000")
	m := &mission{ID: "example", owner: a.session(req), expires: time.Now().Add(time.Hour), Status: "done", Result: "FIN"}
	a.jobs = map[string]*mission{"example": m}
	for i := 0; i < 2; i++ {
		w := httptest.NewRecorder()
		a.ServeHTTP(w, req.Clone(context.Background()))
		if w.Code != 200 || !strings.Contains(w.Body.String(), "FIN") {
			t.Fatalf("resume failed %d", w.Code)
		}
	}
	m.expires = time.Now().Add(-time.Minute)
	w := httptest.NewRecorder()
	a.ServeHTTP(w, req)
	if w.Code != 404 {
		t.Fatal(w.Code)
	}
}
