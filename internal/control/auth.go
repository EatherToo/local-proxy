package control

import (
	"crypto/subtle"
	"net/http"
	"strings"
)

func (s *Server) authorize(r *http.Request) *APIError {
	if origin := r.Header.Get("Origin"); origin != "" {
		return &APIError{Code: "origin_forbidden", Message: "拒绝带 Origin 的请求"}
	}
	wantHost := "127.0.0.1:" + itoa(s.Port)
	if r.Host != wantHost {
		return &APIError{Code: "host_forbidden", Message: "Host 必须为控制端口"}
	}
	auth := r.Header.Get("Authorization")
	const p = "Bearer "
	if !strings.HasPrefix(auth, p) {
		return &APIError{Code: "unauthorized", Message: "缺少 Bearer token"}
	}
	token := strings.TrimSpace(auth[len(p):])
	if subtle.ConstantTimeCompare([]byte(token), []byte(s.Coord.Token())) != 1 {
		return &APIError{Code: "unauthorized", Message: "token 无效"}
	}
	return nil
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b [16]byte
	i := len(b)
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	return string(b[i:])
}
