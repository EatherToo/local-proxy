package control

import (
	"bytes"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"

	"localproxy.app/localproxy/internal/app"
)

func TestStartStoppedModeBWithOccupiedConfiguredPort(t *testing.T) {
	busy, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer busy.Close()
	s, c := startTestServer(t)
	candidate := c.Config
	candidate.SetSingleGroupRules("")
	candidate.ModeB.Enabled = false
	candidate.ModeB.LocalPort = uint16(busy.Addr().(*net.TCPAddr).Port)
	saved, err := c.ApplyConfig(t.Context(), candidate.Revision, candidate)
	if err != nil || c.ModeB.Phase != app.PhaseStopped {
		t.Fatalf("editing a stopped port should not bind: %s %v", c.ModeB.Phase, err)
	}
	body, _ := json.Marshal(ModeActionRequest{BaseRevision: saved.Revision})
	req := httptest.NewRequest(http.MethodPost, "/v1/modes/b/start", bytes.NewReader(body))
	rec := httptest.NewRecorder()
	s.handleModeStart("b")(rec, req, "test")
	var env Envelope
	if err := json.Unmarshal(rec.Body.Bytes(), &env); err != nil {
		t.Fatal(err)
	}
	if rec.Code != 409 || env.Error == nil || env.Error.Code != "port_in_use" || c.ModeB.ListenAddress != "" {
		t.Fatalf("expected occupied port without fallback: %d %+v %+v", rec.Code, env.Error, c.ModeB)
	}
}
