package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"image/jpeg"
	"io"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
)

const memoryPath = "/v1/edith/memory"

var memoryLock sync.Mutex
var entryID = regexp.MustCompile("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

type record struct {
	ID      string    `json:"id"`
	Text    string    `json:"text"`
	JPEG    string    `json:"jpeg,omitempty"`
	Visual  []float64 `json:"visual,omitempty"`
	Vector  []float64 `json:"vector,omitempty"`
	Version int       `json:"version,omitempty"`
}

func cosine(a, b []float64) float64 {
	if len(a) == 0 || len(a) != len(b) {
		return -1
	}
	var ab, aa, bb float64
	for i, x := range a {
		ab += x * b[i]
		aa += x * x
		bb += b[i] * b[i]
	}
	if aa == 0 || bb == 0 {
		return -1
	}
	return ab / math.Sqrt(aa*bb)
}
func (a *relay) memory(w http.ResponseWriter, r *http.Request) {
	owner := a.session(r)
	dir := os.Getenv("STATE_DIRECTORY")
	if owner == "" || !filepath.IsAbs(dir) {
		fail(w, 503)
		return
	}
	var input record
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 2<<20))
	d.DisallowUnknownFields()
	if d.Decode(&input) != nil || d.Decode(new(any)) != io.EOF || len(input.Visual) > 4096 || len(input.Vector) > 2048 || len(input.Text) > 8192 {
		fail(w, 400)
		return
	}
	for _, x := range append(input.Vector, input.Visual...) {
		if math.Abs(x) > 1e6 {
			fail(w, 400)
			return
		}
	}
	if r.Method != "POST" && !entryID.MatchString(input.ID) {
		fail(w, 400)
		return
	}
	if r.Method == "PUT" {
		if strings.TrimSpace(input.Text) == "" {
			fail(w, 400)
			return
		}
		if input.JPEG != "" {
			conf, err := jpeg.DecodeConfig(base64.NewDecoder(base64.StdEncoding, strings.NewReader(input.JPEG)))
			if err != nil || conf.Width > 1024 || conf.Height > 1024 || len(input.JPEG) > 1100000 {
				fail(w, 400)
				return
			}
		}
	}
	key := hmac.New(sha256.New, []byte(a.mobile))
	key.Write([]byte("memory-v1/" + owner))
	block, _ := aes.NewCipher(key.Sum(nil))
	box, _ := cipher.NewGCM(block)
	folder := filepath.Join(dir, hex.EncodeToString([]byte(owner)))
	memoryLock.Lock()
	defer memoryLock.Unlock()
	if os.MkdirAll(folder, 0700) != nil {
		fail(w, 500)
		return
	}
	path := filepath.Join(folder, input.ID+".bin")
	files, err := os.ReadDir(folder)
	if err != nil {
		fail(w, 500)
		return
	}
	switch r.Method {
	case "DELETE":
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			fail(w, 500)
			return
		}
		w.WriteHeader(204)
	case "PUT":
		if _, err := os.Stat(path); os.IsNotExist(err) && len(files) >= 100 {
			fail(w, 409)
			return
		}
		raw, _ := json.Marshal(input)
		nonce := make([]byte, box.NonceSize())
		if _, err := rand.Read(nonce); err != nil {
			fail(w, 500)
			return
		}
		enc := box.Seal(nonce, nonce, raw, []byte(input.ID))
		if os.WriteFile(path+".tmp", enc, 0600) != nil || os.Rename(path+".tmp", path) != nil {
			os.Remove(path + ".tmp")
			fail(w, 500)
			return
		}
		w.WriteHeader(204)
	case "POST":
		type hit struct {
			ID    string  `json:"id"`
			Text  string  `json:"text"`
			Score float64 `json:"score"`
			JPEG  string  `json:"jpeg,omitempty"`
		}
		hits := []hit{}
		for _, file := range files {
			id := strings.TrimSuffix(file.Name(), ".bin")
			if !entryID.MatchString(id) {
				continue
			}
			b, err := os.ReadFile(filepath.Join(folder, file.Name()))
			n := box.NonceSize()
			if err != nil || len(b) <= n {
				fail(w, 500)
				return
			}
			raw, err := box.Open(nil, b[:n], b[n:], []byte(id))
			var item record
			if err != nil || json.Unmarshal(raw, &item) != nil {
				fail(w, 500)
				return
			}
			score := -1.0
			if input.Version == item.Version {
				score = cosine(input.Vector, item.Vector)
			}
			if len(input.Visual) > 0 {
				score = cosine(input.Visual, item.Visual)
			}
			if input.Text != "" && strings.Contains(strings.ToLower(item.Text), strings.ToLower(input.Text)) {
				score = 1
			}
			if input.ID == id {
				score = 2
			}
			if score >= 0.4 {
				hits = append(hits, hit{id, item.Text, score, item.JPEG})
				sort.Slice(hits, func(i, j int) bool { return hits[i].Score > hits[j].Score })
				if len(hits) > 3 {
					hits = hits[:3]
				}
			}
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(hits)
	default:
		fail(w, 405)
	}
}
