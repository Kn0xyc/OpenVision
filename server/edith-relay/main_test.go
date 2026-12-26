package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"image"
	"image/jpeg"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

type fakeTransport struct{ http.Handler }

func (f fakeTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	w := httptest.NewRecorder()
	f.ServeHTTP(w, r)
	return w.Result(), nil
}
func TestRelay(t *testing.T) {
	var hits int
	server := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits++
		b, _ := io.ReadAll(r.Body)
		if r.URL.Path != chatPath || r.Header.Get("Authorization") != "Bearer INTERNAL" || r.Header.Get("X-Hermes-Session-Key") != "" || strings.Contains(string(b), "INJECT") || !strings.Contains(string(b), "hermes-r318") {
			t.Error("wrong upstream request")
		}
		io.WriteString(w, `{"choices":[{"message":{"content":"EDITH_OK"}}]}`)
	})
	a := &relay{base: "http://127.0.0.1:8642", mobile: "TEST", upstream: "INTERNAL", busy: make(chan struct{}, 1), client: &http.Client{Transport: fakeTransport{server}}}
	call := func(method, path, key, body string, want int) {
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+key)
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("X-Hermes-Session-Key", "INJECT")
		w := httptest.NewRecorder()
		a.ServeHTTP(w, r)
		if w.Code != want {
			t.Errorf("%s got %d expected %d", path, w.Code, want)
		}
		if want == 200 && path == chatPath && !strings.Contains(w.Body.String(), "EDITH_OK") {
			t.Error("missing reply")
		}
	}
	call("GET", capPath, "wrong", "", 401)
	call("GET", capPath, "TEST", "", 200)
	call("GET", "/v1/models", "TEST", "", 404)
	call("POST", chatPath+"?x=1", "TEST", "", 404)
	call("POST", chatPath, "TEST", "{}", 400)
	call("POST", chatPath, "TEST", `{"model":"hermes-agent","messages":[{"role":"user","content":"ok"}],"tools":[]}`, 400)
	call("POST", chatPath, "TEST", `{"model":"hermes-agent","messages":[{"role":"user","content":[{"type":"text","text":"ok"},{"type":"image_url","image_url":{"url":"http://example.org"}}]}]}`, 400)
	const msg = `{"model":"hermes-agent","messages":[{"role":"system","content":"INJECT"},{"role":"user","content":"Bonjour"}]}`
	call("POST", chatPath, "TEST", msg, 200)
	call("POST", chatPath, "TEST", msg, 429)
	if hits != 1 {
		t.Error(hits)
	}
}
func TestJPEG(t *testing.T) {
	var jpg bytes.Buffer
	jpeg.Encode(&jpg, image.NewRGBA(image.Rect(0, 0, 8, 8)), nil)
	b := []byte(`{"model":"hermes-agent","messages":[{"role":"user","content":[{"type":"text","text":"Lis ce texte"},{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,` + base64.StdEncoding.EncodeToString(jpg.Bytes()) + `"}}]}]}`)
	out, ok := clean(b)
	if !ok || !json.Valid(out) || !strings.Contains(string(out), "image/jpeg") {
		t.Fatal("photo")
	}
}
