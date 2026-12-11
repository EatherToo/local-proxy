package config

import (
	"fmt"
	"net"
	"net/url"
	"strconv"
	"strings"

	"golang.org/x/net/idna"
)

type NormalizedBackend struct {
	URL      url.URL
	Display  string
}

type NormalizedEntry struct {
	Mode      Mode
	Key       string // a:<host>:443 or b:<port>:<prefix>
	Host      string
	Port      uint16
	Prefix    string
	Display   string
}

func NormalizeBackend(raw string) (NormalizedBackend, string, error) {
	s := strings.TrimSpace(raw)
	if s == "" {
		return NormalizedBackend{}, "backend_empty", fmt.Errorf("空后端")
	}
	if strings.ContainsAny(s, " \t") {
		return NormalizedBackend{}, "backend_whitespace", fmt.Errorf("后端含空白")
	}
	if !strings.Contains(s, "://") {
		// host:port → http://
		host, port, err := splitHostPortStrict(s)
		if err != nil {
			return NormalizedBackend{}, "backend_ambiguous", fmt.Errorf("无 scheme 时必须写 host:port")
		}
		s = "http://" + joinHostPort(host, port)
	}
	u, err := url.Parse(s)
	if err != nil {
		return NormalizedBackend{}, "backend_invalid_url", err
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return NormalizedBackend{}, "backend_scheme", fmt.Errorf("仅支持 http/https")
	}
	if u.User != nil {
		return NormalizedBackend{}, "backend_userinfo", fmt.Errorf("不允许 userinfo")
	}
	if u.RawQuery != "" || u.Fragment != "" {
		return NormalizedBackend{}, "backend_query_fragment", fmt.Errorf("不允许 query/fragment")
	}
	if u.Path != "" && u.Path != "/" {
		return NormalizedBackend{}, "backend_path_unsupported", fmt.Errorf("一期后端路径仅允许空或 /")
	}
	host := u.Hostname()
	if host == "" {
		return NormalizedBackend{}, "backend_host_empty", fmt.Errorf("主机为空")
	}
	if strings.ContainsAny(host, "%\x00") {
		return NormalizedBackend{}, "backend_host_invalid", fmt.Errorf("非法主机")
	}
	asciiHost, err := normalizeHost(host)
	if err != nil {
		return NormalizedBackend{}, "backend_idna", err
	}
	port := u.Port()
	if port == "" {
		if u.Scheme == "https" {
			port = "443"
		} else {
			port = "80"
		}
	}
	pn, err := strconv.Atoi(port)
	if err != nil || pn < 1 || pn > 65535 {
		return NormalizedBackend{}, "backend_port", fmt.Errorf("端口非法")
	}
	u.Host = joinHostPort(asciiHost, port)
	u.Path = ""
	u.RawPath = ""
	u.Opaque = ""
	return NormalizedBackend{URL: *u, Display: u.String()}, "", nil
}

func NormalizeEntryA(raw string) (NormalizedEntry, string, error) {
	s := strings.TrimSpace(raw)
	u, err := url.Parse(s)
	if err != nil {
		return NormalizedEntry{}, "entry_invalid_url", err
	}
	if u.Scheme != "https" {
		return NormalizedEntry{}, "entry_a_scheme", fmt.Errorf("模式 A 入口必须是 https://域名")
	}
	if u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return NormalizedEntry{}, "entry_extra", fmt.Errorf("入口不允许 userinfo/query/fragment")
	}
	if u.Path != "" && u.Path != "/" {
		return NormalizedEntry{}, "entry_a_path", fmt.Errorf("模式 A 入口不允许路径")
	}
	host := u.Hostname()
	if host == "" || net.ParseIP(host) != nil {
		return NormalizedEntry{}, "entry_a_host", fmt.Errorf("模式 A 入口必须是 DNS 域名")
	}
	if strings.Contains(host, "*") {
		return NormalizedEntry{}, "entry_a_wildcard", fmt.Errorf("不允许通配符")
	}
	port := u.Port()
	if port != "" && port != "443" {
		return NormalizedEntry{}, "entry_a_port", fmt.Errorf("模式 A 仅支持 443")
	}
	ascii, err := normalizeHost(host)
	if err != nil {
		return NormalizedEntry{}, "entry_idna", err
	}
	key := fmt.Sprintf("a:%s:443", ascii)
	return NormalizedEntry{
		Mode: ModeA, Key: key, Host: ascii, Port: 443, Prefix: "",
		Display: "https://" + ascii,
	}, "", nil
}

func NormalizeEntryB(raw string, expectedPort uint16) (NormalizedEntry, string, error) {
	s := strings.TrimSpace(raw)
	if strings.HasPrefix(strings.ToLower(s), "http://") || strings.HasPrefix(strings.ToLower(s), "https://") {
		return NormalizedEntry{}, "entry_b_scheme", fmt.Errorf("模式 B 入口文本不要写 http://，使用 127.0.0.1:port[/prefix]")
	}
	hostPort, prefix, _ := strings.Cut(s, "/")
	if prefix != "" || strings.Contains(s, "/") {
		// re-split keeping leading slash semantics
		idx := strings.Index(s, "/")
		if idx >= 0 {
			hostPort = s[:idx]
			prefix = s[idx:]
		}
	} else {
		prefix = "/"
	}
	host, portStr, err := net.SplitHostPort(hostPort)
	if err != nil {
		// maybe host:port without brackets issues
		return NormalizedEntry{}, "entry_b_hostport", fmt.Errorf("入口需为 127.0.0.1:port 或 localhost:port")
	}
	if host != "127.0.0.1" && !strings.EqualFold(host, "localhost") {
		return NormalizedEntry{}, "entry_b_host", fmt.Errorf("模式 B 入口主机必须是 127.0.0.1 或 localhost")
	}
	pn, err := strconv.Atoi(portStr)
	if err != nil || pn < 1 || pn > 65535 {
		return NormalizedEntry{}, "entry_b_port", fmt.Errorf("端口非法")
	}
	if uint16(pn) != expectedPort {
		return NormalizedEntry{}, "entry_b_port_mismatch", fmt.Errorf("入口端口必须等于 mode_b.local_port")
	}
	normPrefix, code, err := normalizePrefix(prefix)
	if err != nil {
		return NormalizedEntry{}, code, err
	}
	key := fmt.Sprintf("b:%d:%s", pn, normPrefix)
	display := fmt.Sprintf("http://127.0.0.1:%d", pn)
	if normPrefix != "/" {
		display += normPrefix
	} else {
		display += "/"
	}
	return NormalizedEntry{
		Mode: ModeB, Key: key, Host: "127.0.0.1", Port: uint16(pn), Prefix: normPrefix, Display: display,
	}, "", nil
}

func normalizePrefix(p string) (string, string, error) {
	if p == "" {
		p = "/"
	}
	if !strings.HasPrefix(p, "/") {
		return "", "entry_b_prefix", fmt.Errorf("前缀必须以 / 开头")
	}
	if p != "/" && strings.HasSuffix(p, "/") {
		p = strings.TrimSuffix(p, "/")
	}
	for _, r := range p {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') ||
			r == '-' || r == '_' || r == '.' || r == '~' || r == '/' {
			continue
		}
		return "", "entry_b_prefix_chars", fmt.Errorf("前缀仅允许 ASCII unreserved 与 /")
	}
	if strings.Contains(p, "//") {
		return "", "entry_b_prefix_slash", fmt.Errorf("前缀不允许重复斜线")
	}
	return p, "", nil
}

func normalizeHost(host string) (string, error) {
	host = strings.TrimSuffix(host, ".")
	if ip := net.ParseIP(host); ip != nil {
		return host, nil
	}
	ascii, err := idna.Lookup.ToASCII(host)
	if err != nil {
		return "", err
	}
	return strings.ToLower(ascii), nil
}

func splitHostPortStrict(s string) (host, port string, err error) {
	if strings.HasPrefix(s, "[") {
		return net.SplitHostPort(s)
	}
	i := strings.LastIndex(s, ":")
	if i <= 0 || i == len(s)-1 {
		return "", "", fmt.Errorf("need host:port")
	}
	return s[:i], s[i+1:], nil
}

func joinHostPort(host, port string) string {
	if strings.Contains(host, ":") && !strings.HasPrefix(host, "[") {
		return net.JoinHostPort(host, port)
	}
	if port == "" {
		return host
	}
	return host + ":" + port
}
