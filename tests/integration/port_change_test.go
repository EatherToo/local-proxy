package integration

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"reflect"
	"testing"
	"time"

	"flashproxy.app/flashproxy/internal/app"
	"flashproxy.app/flashproxy/internal/config"
	"flashproxy.app/flashproxy/internal/control"
)

func TestModeBPortChange(t *testing.T) {
	streamEnd := make(chan struct{})
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/stream" {
			w.Header().Set("Content-Type", "text/event-stream")
			fmt.Fprintln(w, "data: started")
			w.(http.Flusher).Flush()
			select {
			case <-streamEnd:
				fmt.Fprintln(w, "data: finished")
			case <-r.Context().Done():
			}
			return
		}
		fmt.Fprint(w, "forwarded")
	}))
	defer upstream.Close()
	defer func() {
		select {
		case <-streamEnd:
		default:
			close(streamEnd)
		}
	}()
	c, err := app.NewCoordinator(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	s := control.NewServer(c)
	if err := s.Start(); err != nil {
		t.Fatal(err)
	}
	defer s.Shutdown(context.Background())
	oldPort := freePort(t)
	makeCandidate := func(cfg config.Config, port int) config.Config {
		cfg.ModeB.LocalPort = uint16(port)
		cfg.ModeB.Enabled = true
		cfg.SetSingleGroupRules(fmt.Sprintf("# keep\n%s localhost:%d", upstream.URL, port))
		return cfg
	}
	old, err := c.ApplyConfig(t.Context(), c.Config.Revision, makeCandidate(c.Config, oldPort))
	if err != nil {
		t.Fatal(err)
	}
	if err := c.StartModeB(t.Context()); err != nil {
		t.Fatal(err)
	}
	defer c.StopModeB(context.Background())
	type configReply struct {
		Error struct {
			Code    string `json:"code"`
			Details struct {
				Revision uint64 `json:"current_revision"`
			} `json:"details"`
		} `json:"error"`
	}
	requestNo := 0
	apply := func(cfg config.Config) (int, configReply) {
		t.Helper()
		body, err := json.Marshal(control.ApplyRequest{BaseRevision: cfg.Revision, Candidate: cfg})
		if err != nil {
			t.Fatal(err)
		}
		req, err := http.NewRequest(http.MethodPut, fmt.Sprintf("http://127.0.0.1:%d/v1/config", s.Port), bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Authorization", "Bearer "+c.Token())
		req.Header.Set("Content-Type", "application/json")
		requestNo++
		req.Header.Set("Idempotency-Key", fmt.Sprintf("00000000-0000-4000-8000-%012d", requestNo))
		client := &http.Client{Timeout: 2 * time.Second}
		resp, err := client.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		var reply configReply
		if err := json.NewDecoder(resp.Body).Decode(&reply); err != nil {
			t.Fatal(err)
		}
		return resp.StatusCode, reply
	}
	get := func(port int, path string) *http.Response {
		t.Helper()
		resp, err := (&http.Client{Timeout: 8 * time.Second}).Get(fmt.Sprintf("http://127.0.0.1:%d%s", port, path))
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}
	assertForwarded := func(port int) {
		t.Helper()
		resp := get(port, "/check")
		defer resp.Body.Close()
		body, err := io.ReadAll(resp.Body)
		if err != nil || resp.StatusCode != 200 || string(body) != "forwarded" {
			t.Fatalf("unexpected proxy result: %d %q %v", resp.StatusCode, body, err)
		}
	}

	busy, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer busy.Close()
	newPort := busy.Addr().(*net.TCPAddr).Port
	status, reply := apply(makeCandidate(old, newPort))
	if status != 409 || reply.Error.Code != "port_in_use" || reply.Error.Details.Revision != old.Revision {
		t.Errorf("occupied port: expected 409 port_in_use with revision %d, got %d %+v", old.Revision, status, reply)
	}
	persisted, err := c.Store.Load()
	if err != nil || !reflect.DeepEqual(persisted, old) {
		t.Fatalf("occupied port modified config: %+v %v", persisted, err)
	}
	assertForwarded(oldPort)
	stream := get(oldPort, "/stream")
	defer stream.Body.Close()
	reader := bufio.NewReader(stream.Body)
	if first, err := reader.ReadString('\n'); first != "data: started\n" || err != nil {
		t.Fatalf("open stream %q %v", first, err)
	}
	if err := busy.Close(); err != nil {
		t.Fatal(err)
	}
	status, reply = apply(makeCandidate(old, newPort))
	if status != 200 {
		t.Fatalf("swap: %d %+v", status, reply)
	}
	assertForwarded(newPort)
	if ln, err := net.DialTimeout("tcp4", fmt.Sprintf("127.0.0.1:%d", oldPort), time.Second); err == nil {
		ln.Close()
		t.Fatal("old listener still accepts connections")
	}
	close(streamEnd)
	if rest, err := io.ReadAll(reader); err != nil || string(rest) != "data: finished\n" {
		t.Fatalf("swap interrupted old stream: %q %v", rest, err)
	}
	persisted, err = c.Store.Load()
	if err != nil || persisted.Revision != old.Revision+1 || persisted.ModeB != makeCandidate(old, newPort).ModeB {
		t.Fatalf("swapped config not persisted: %+v %v", persisted, err)
	}
}
