package main

import (
	"flag"
	"fmt"
	"net/http"
	"time"
)

func main() {
	addr := flag.String("addr", "127.0.0.1:18080", "listen")
	flag.Parse()
	mux := http.NewServeMux()
	mux.HandleFunc("/echo", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain")
		fmt.Fprintf(w, "method=%s auth=%v\n", r.Method, r.Header.Get("Authorization") != "")
	})
	mux.HandleFunc("/sse", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fl := w.(http.Flusher)
		fmt.Fprintf(w, "data: hello\n\n")
		fl.Flush()
		time.Sleep(50 * time.Millisecond)
		fmt.Fprintf(w, "data: world\n\n")
		fl.Flush()
	})
	mux.HandleFunc("/slow-headers", func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(2 * time.Second)
		w.WriteHeader(200)
		_, _ = w.Write([]byte("ok"))
	})
	fmt.Println("upstream on", *addr)
	_ = http.ListenAndServe(*addr, mux)
}
