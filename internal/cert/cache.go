package cert

import (
	"crypto/tls"
	"crypto/x509"
	"fmt"
	"sync"
	"time"

	"golang.org/x/sync/singleflight"
)

var ErrCAExpired = fmt.Errorf("ca_expired")

type Cache struct {
	mu    sync.Mutex
	items map[string]*tls.Certificate
	order []string
	max   int
	sf    singleflight.Group
	auth  *Authority
}

func NewCache(a *Authority, max int) *Cache {
	if max <= 0 {
		max = 1024
	}
	return &Cache{items: make(map[string]*tls.Certificate), max: max, auth: a}
}

func (c *Cache) GetOrIssue(host string) (*tls.Certificate, error) {
	key := fmt.Sprintf("%d:%s", c.auth.Generation, host)
	c.mu.Lock()
	if cert, ok := c.items[key]; ok {
		if cert.Leaf != nil && time.Until(cert.Leaf.NotAfter) > 24*time.Hour {
			c.mu.Unlock()
			return cert, nil
		}
		delete(c.items, key)
	}
	c.mu.Unlock()

	v, err, _ := c.sf.Do(key, func() (any, error) {
		cert, err := IssueLeaf(c.auth, host)
		if err != nil {
			return nil, err
		}
		if len(cert.Certificate) > 0 {
			leaf, err := x509.ParseCertificate(cert.Certificate[0])
			if err == nil {
				cert.Leaf = leaf
			}
		}
		c.mu.Lock()
		c.items[key] = cert
		c.order = append(c.order, key)
		for len(c.order) > c.max {
			old := c.order[0]
			c.order = c.order[1:]
			delete(c.items, old)
		}
		c.mu.Unlock()
		return cert, nil
	})
	if err != nil {
		return nil, err
	}
	return v.(*tls.Certificate), nil
}

func (c *Cache) InvalidateGeneration() {
	c.mu.Lock()
	c.items = make(map[string]*tls.Certificate)
	c.order = nil
	c.mu.Unlock()
}

func (c *Cache) Len() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return len(c.items)
}
