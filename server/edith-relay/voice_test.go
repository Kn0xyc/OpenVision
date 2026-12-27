package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestPiperIntegration(t *testing.T) {
	if os.Getenv("EDITH_TEST_PIPER") != "1" {
		t.Skip("requires local test voice")
	}
	a := &relay{mobile: "test-only", client: &http.Client{Transport: &http.Transport{Proxy: nil}}}
	r := httptest.NewRequest("POST", speechPath, strings.NewReader(`{"text":"Bonjour, je suis Édith. On reprend la visite ?","speed":1.02}`))
	r.Header.Set("Authorization", "Bearer test-only")
	r.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	a.ServeHTTP(w, r)
	if w.Code != 200 || w.Body.Len() < 10000 || w.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("status %d size %d", w.Code, w.Body.Len())
	}
	t.Log("WAV bytes", w.Body.Len())
}

func TestSpeechBoundary(t *testing.T) {
	hits := 0
	a := &relay{mobile: "test", client: &http.Client{Transport: fakeTransport{http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits++
		if r.URL.String() != "http://127.0.0.1:18645/voice" || r.Header.Get("Authorization") != "" {
			t.Fatal("unexpected target or forwarded credentials")
		}
		if hits == 1 {
			io.WriteString(w, "RIFF0000WAVE"+strings.Repeat("x", 50))
		} else {
			io.WriteString(w, "invalid")
		}
	})}}}
	const good = `{"text":"Bonjour Édith","speed":1}`
	for _, tc := range []struct {
		key, body string
		status    int
	}{
		{"", good, 401}, {"test", `{"text":"ok","speed":5}`, 400}, {"test", `{"text":"ok","speed":1,"url":"http://x"}`, 400},
		{"test", good, 200}, {"test", good, 502},
	} {
		r := httptest.NewRequest("POST", speechPath, strings.NewReader(tc.body))
		r.Header.Set("Authorization", "Bearer "+tc.key)
		r.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		a.ServeHTTP(w, r)
		if w.Code != tc.status {
			t.Errorf("status %d expected %d", w.Code, tc.status)
		}
		if tc.status == 200 && w.Header().Get("Content-Type") != "audio/wav" {
			t.Fatal("wrong mime")
		}
	}
	if hits != 2 {
		t.Fatal(hits)
	}
}
