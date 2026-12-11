package forward

import (
	"net/http"
	"strings"
)

func IsPreflight(r *http.Request) bool {
	return r.Method == http.MethodOptions &&
		r.Header.Get("Origin") != "" &&
		r.Header.Get("Access-Control-Request-Method") != ""
}

func ValidOrigin(origin string) bool {
	if origin == "null" {
		return true
	}
	if origin == "" {
		return false
	}
	if strings.ContainsAny(origin, " \t\r\n") {
		return false
	}
	return strings.HasPrefix(origin, "http://") || strings.HasPrefix(origin, "https://")
}

func HandlePreflight(w http.ResponseWriter, r *http.Request) {
	origin := r.Header.Get("Origin")
	if !ValidOrigin(origin) {
		WriteError(w, http.StatusBadRequest, CodeInvalidRequest, "无效 Origin")
		return
	}
	clearCORS(w.Header())
	w.Header().Set("Access-Control-Allow-Origin", origin)
	w.Header().Set("Access-Control-Allow-Credentials", "true")
	w.Header().Set("Access-Control-Allow-Methods", mergeMethods(r.Header.Get("Access-Control-Request-Method")))
	reqHeaders := r.Header.Get("Access-Control-Request-Headers")
	if reqHeaders == "" {
		reqHeaders = "authorization, content-type"
	} else {
		reqHeaders = reqHeaders + ", authorization, content-type"
	}
	w.Header().Set("Access-Control-Allow-Headers", reqHeaders)
	w.Header().Set("Access-Control-Max-Age", "600")
	if r.Header.Get("Access-Control-Request-Private-Network") == "true" {
		w.Header().Set("Access-Control-Allow-Private-Network", "true")
	}
	appendVary(w.Header(), "Origin")
	w.WriteHeader(http.StatusNoContent)
}

func InjectCORS(h http.Header, r *http.Request) {
	clearCORS(h)
	origin := r.Header.Get("Origin")
	if origin == "" {
		h.Set("Access-Control-Allow-Origin", "*")
	} else if ValidOrigin(origin) {
		h.Set("Access-Control-Allow-Origin", origin)
		h.Set("Access-Control-Allow-Credentials", "true")
	} else {
		return
	}
	h.Set("Access-Control-Allow-Methods", "GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS")
	h.Set("Access-Control-Allow-Headers", "authorization, content-type")
	appendVary(h, "Origin")
}

func clearCORS(h http.Header) {
	for k := range h {
		if strings.HasPrefix(strings.ToLower(k), "access-control-allow-") ||
			strings.EqualFold(k, "Access-Control-Max-Age") {
			h.Del(k)
		}
	}
}

func appendVary(h http.Header, v string) {
	cur := h.Get("Vary")
	if cur == "" {
		h.Set("Vary", v)
		return
	}
	for _, p := range strings.Split(cur, ",") {
		if strings.EqualFold(strings.TrimSpace(p), v) {
			return
		}
	}
	h.Set("Vary", cur+", "+v)
}

func mergeMethods(reqMethod string) string {
	base := []string{"GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"}
	if reqMethod == "" {
		return strings.Join(base, ", ")
	}
	up := strings.ToUpper(reqMethod)
	for _, m := range base {
		if m == up {
			return strings.Join(base, ", ")
		}
	}
	return strings.Join(append(base, up), ", ")
}
