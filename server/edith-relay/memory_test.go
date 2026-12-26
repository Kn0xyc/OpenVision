package main

import (
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestMemory(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("STATE_DIRECTORY", dir)
	a := &relay{mobile: "private"}
	call := func(method, owner, body string, want int) string {
		r := httptest.NewRequest(method, memoryPath, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer private")
		r.Header.Set("X-Hermes-Session-Key", "openvision:glasses:00000000-0000-0000-0000-00000000000"+owner)
		w := httptest.NewRecorder()
		a.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%s got %d expected %d", method, w.Code, want)
		}
		return w.Body.String()
	}
	const id = "00000000-0000-0000-0000-000000000000"
	const query = `{"text":"voiture","vector":[0.9,0.1],"version":1}`
	call("PUT", "0", `{"id":"../foo","text":"auto"}`, 400)
	call("PUT", "0", `{"id":"`+id+`","text":"automobile","visual":[0,1],"vector":[1,0],"version":1}`, 204)
	files, _ := filepath.Glob(filepath.Join(dir, "*", "*.bin"))
	if len(files) != 1 {
		t.Fatal(files)
	}
	b, err := os.ReadFile(files[0])
	if err != nil || strings.Contains(string(b), "automobile") {
		t.Fatal("not protected")
	}
	a = &relay{mobile: "private"}
	if !strings.Contains(call("POST", "0", `{"visual":[0,1]}`, 200), "automobile") {
		t.Fatal("visual match")
	}
	if !strings.Contains(call("POST", "0", query, 200), "automobile") {
		t.Fatal("lost after restart")
	}
	if strings.Contains(call("POST", "1", query, 200), "automobile") {
		t.Fatal("wrong owner")
	}
	if strings.Contains(call("POST", "0", `{"vector":[1,0],"version":2}`, 200), "automobile") {
		t.Fatal("version mismatch")
	}
	call("DELETE", "0", `{"id":"`+id+`"}`, 204)
	if strings.Contains(call("POST", "0", query, 200), "automobile") {
		t.Fatal("deletion")
	}
}
