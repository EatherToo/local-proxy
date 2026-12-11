package forward

import (
	"encoding/json"
	"net/http"
)

type ErrorBody struct {
	Error struct {
		Code    string `json:"code"`
		Message string `json:"message"`
	} `json:"error"`
}

func WriteError(w http.ResponseWriter, status int, code, message string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	var b ErrorBody
	b.Error.Code = code
	b.Error.Message = message
	_ = json.NewEncoder(w).Encode(b)
}

const (
	CodeUpstreamConnect = "upstream_connect_failed"
	CodeUpstreamTLS     = "upstream_tls_failed"
	CodeUpstreamHeader  = "upstream_header_timeout"
	CodeCapacity        = "capacity_exceeded"
	CodeInvalidRequest  = "invalid_request"
	CodeClientCancel    = "client_cancelled"
	CodeUpstreamStream  = "upstream_stream_failed"
	CodeUpgrade         = "upgrade_unsupported"
	CodeRouteRemoved    = "route_removed"
)
