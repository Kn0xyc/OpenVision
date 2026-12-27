package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"
)

const speechPath = "/v1/edith/speech"

var voiceSlots = make(chan struct{}, 3)

func (a *relay) speech(w http.ResponseWriter, r *http.Request) {
	if r.Method != "POST" {
		fail(w, 405)
		return
	}
	if strings.TrimSpace(strings.Split(r.Header.Get("Content-Type"), ";")[0]) != "application/json" {
		fail(w, 415)
		return
	}
	var in struct {
		Text  string  `json:"text"`
		Speed float64 `json:"speed"`
	}
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192))
	d.DisallowUnknownFields()
	if d.Decode(&in) != nil || d.Decode(new(any)) != io.EOF || strings.TrimSpace(in.Text) == "" || utf8.RuneCountInString(in.Text) > 900 || in.Speed < 0.82 || in.Speed > 1.18 {
		fail(w, 400)
		return
	}
	select {
	case voiceSlots <- struct{}{}:
		defer func() { <-voiceSlots }()
	default:
		fail(w, 429)
		return
	}
	data, _ := json.Marshal(in)
	ctx, cancel := context.WithTimeout(r.Context(), 9*time.Second)
	defer cancel()
	req, _ := http.NewRequestWithContext(ctx, "POST", "http://127.0.0.1:18645/voice", bytes.NewReader(data))
	req.Header.Set("Content-Type", "application/json")
	res, err := a.client.Do(req)
	if err != nil {
		fail(w, 503)
		return
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		fail(w, 502)
		return
	}
	wav, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil || len(wav) <= 44 || len(wav) > limit || string(wav[:4]) != "RIFF" || string(wav[8:12]) != "WAVE" {
		fail(w, 502)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "audio/wav")
	w.Write(wav)
}
