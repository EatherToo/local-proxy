package localin

import (
	"net"
	"testing"
)

func TestListenErrorUserMessagePortInUse(t *testing.T) {
	err := &ListenError{
		Code: "port_in_use",
		Err:  &net.OpError{Op: "listen", Net: "tcp4", Addr: &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 10086}, Err: errAddrInUse{}},
	}
	msg := err.UserMessage()
	if msg != "端口 10086 已被占用，请更换端口或关闭占用进程后重试" {
		t.Fatalf("got %q", msg)
	}
}

type errAddrInUse struct{}

func (errAddrInUse) Error() string { return "bind: address already in use" }
