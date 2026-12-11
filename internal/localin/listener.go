package localin

import (
	"context"
	"fmt"
	"net"
	"sync"
	"time"
)

type ListenerHandle struct {
	ln       net.Listener
	mu       sync.Mutex
	conns    map[net.Conn]struct{}
	accepting bool
}

func Listen(port uint16) (*ListenerHandle, error) {
	ln, err := net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		return nil, classifyListenErr(err)
	}
	return &ListenerHandle{ln: ln, conns: make(map[net.Conn]struct{}), accepting: true}, nil
}

func (h *ListenerHandle) Addr() net.Addr { return h.ln.Addr() }

func (h *ListenerHandle) Accept() (net.Conn, error) {
	c, err := h.ln.Accept()
	if err != nil {
		return nil, err
	}
	h.mu.Lock()
	if !h.accepting {
		h.mu.Unlock()
		_ = c.Close()
		return nil, net.ErrClosed
	}
	h.conns[c] = struct{}{}
	h.mu.Unlock()
	return &trackedConn{Conn: c, h: h}, nil
}

func (h *ListenerHandle) StopAccepting() error {
	h.mu.Lock()
	h.accepting = false
	h.mu.Unlock()
	return h.ln.Close()
}

func (h *ListenerHandle) Drain(ctx context.Context) error {
	deadline, ok := ctx.Deadline()
	if !ok {
		deadline = time.Now().Add(10 * time.Second)
	}
	for {
		h.mu.Lock()
		n := len(h.conns)
		h.mu.Unlock()
		if n == 0 {
			return nil
		}
		if time.Now().After(deadline) {
			return context.DeadlineExceeded
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(50 * time.Millisecond):
		}
	}
}

func (h *ListenerHandle) CloseAll() error {
	h.mu.Lock()
	defer h.mu.Unlock()
	for c := range h.conns {
		_ = c.Close()
		delete(h.conns, c)
	}
	return h.ln.Close()
}

func (h *ListenerHandle) trackRemove(c net.Conn) {
	h.mu.Lock()
	delete(h.conns, c)
	h.mu.Unlock()
}

type trackedConn struct {
	net.Conn
	h *ListenerHandle
}

func (c *trackedConn) Close() error {
	c.h.trackRemove(c.Conn)
	return c.Conn.Close()
}

type ListenError struct {
	Code string
	Err  error
}

func (e *ListenError) Error() string { return e.Code + ": " + e.Err.Error() }
func (e *ListenError) Unwrap() error { return e.Err }

// UserMessage is a Chinese, actionable explanation for control API / UI.
func (e *ListenError) UserMessage() string {
	if e == nil {
		return "监听失败"
	}
	port := 0
	if op, ok := e.Err.(*net.OpError); ok && op.Addr != nil {
		if ta, ok := op.Addr.(*net.TCPAddr); ok {
			port = ta.Port
		}
	}
	switch e.Code {
	case "port_in_use":
		if port > 0 {
			return fmt.Sprintf("端口 %d 已被占用，请更换端口或关闭占用进程后重试", port)
		}
		return "端口已被占用，请更换端口或关闭占用进程后重试"
	default:
		if port > 0 {
			return fmt.Sprintf("无法在 127.0.0.1:%d 监听：%v", port, e.Err)
		}
		return fmt.Sprintf("监听失败：%v", e.Err)
	}
}

func classifyListenErr(err error) error {
	if op, ok := err.(*net.OpError); ok {
		if isAddrInUse(op.Err) {
			return &ListenError{Code: "port_in_use", Err: err}
		}
	}
	return &ListenError{Code: "listen_failed", Err: err}
}

func isAddrInUse(err error) bool {
	s := err.Error()
	return contains(s, "address already in use") || contains(s, "Only one usage of each socket address")
}

func contains(s, sub string) bool {
	return len(s) >= len(sub) && (s == sub || len(sub) == 0 ||
		(len(s) > 0 && (func() bool {
			for i := 0; i+len(sub) <= len(s); i++ {
				if s[i:i+len(sub)] == sub {
					return true
				}
			}
			return false
		})()))
}
