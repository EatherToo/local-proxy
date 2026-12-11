package config

import "testing"

func TestNormalizeBackend_HostPort(t *testing.T) {
	b, code, err := NormalizeBackend("127.0.0.1:5005")
	if err != nil {
		t.Fatalf("%s %v", code, err)
	}
	if b.URL.Scheme != "http" || b.URL.Host != "127.0.0.1:5005" {
		t.Fatalf("%+v", b)
	}
}

func TestNormalizeBackend_PathRejected(t *testing.T) {
	_, code, err := NormalizeBackend("https://host/base")
	if err == nil || code != "backend_path_unsupported" {
		t.Fatalf("code=%s err=%v", code, err)
	}
}

func TestNormalizeBackend_QueryRejected(t *testing.T) {
	_, code, err := NormalizeBackend("https://host?x=1")
	if err == nil || code != "backend_query_fragment" {
		t.Fatalf("code=%s err=%v", code, err)
	}
}

func TestNormalizeBackend_Ambiguous(t *testing.T) {
	_, code, err := NormalizeBackend("example.com")
	if err == nil || code != "backend_ambiguous" {
		t.Fatalf("code=%s err=%v", code, err)
	}
}

func TestNormalizeEntryA_IDNACase(t *testing.T) {
	e, _, err := NormalizeEntryA("https://ExAmple.COM.")
	if err != nil {
		t.Fatal(err)
	}
	if e.Key != "a:example.com:443" {
		t.Fatalf("key=%s", e.Key)
	}
}

func TestNormalizeEntryB_RootAndPrefix(t *testing.T) {
	e, _, err := NormalizeEntryB("127.0.0.1:7890", 7890)
	if err != nil {
		t.Fatal(err)
	}
	if e.Prefix != "/" || e.Key != "b:7890:/" {
		t.Fatalf("%+v", e)
	}
	e2, _, err := NormalizeEntryB("localhost:7890/openai", 7890)
	if err != nil {
		t.Fatal(err)
	}
	if e2.Prefix != "/openai" {
		t.Fatalf("%+v", e2)
	}
}

func TestNormalizeEntryB_PortMismatch(t *testing.T) {
	_, code, err := NormalizeEntryB("127.0.0.1:7891/x", 7890)
	if err == nil || code != "entry_b_port_mismatch" {
		t.Fatalf("%s %v", code, err)
	}
}

func TestNormalizeEntryB_HTTPSchemeRejected(t *testing.T) {
	_, code, err := NormalizeEntryB("http://127.0.0.1:7890/", 7890)
	if err == nil || code != "entry_b_scheme" {
		t.Fatalf("%s %v", code, err)
	}
}
