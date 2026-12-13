package server

import (
	"net/http"
	"testing"
)

func (h *harness) status(host string, headers map[string]string) int {
	h.t.Helper()
	req, _ := http.NewRequest(http.MethodGet, h.url("/api/health"), nil)
	if host != "" {
		req.Host = host
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	res.Body.Close()
	return res.StatusCode
}

func TestTailnetGate(t *testing.T) {
	t.Setenv("POLYFORK_TAILNET_USERS", "")
	h := start(t)
	h.srv.tailnet.lookup = func() string { return "Owner@Example.com" }
	const ts = "mac.tail1234.ts.net"
	for _, c := range []struct {
		name    string
		host    string
		headers map[string]string
		want    int
	}{
		{"loopback", "", nil, 200},
		{"local reverse proxy", "polyfork.localhost", map[string]string{"X-Forwarded-For": "127.0.0.1"}, 200},
		{"dns rebinding page", "evil.example", nil, 403},
		{"owner through tailscale serve", ts, map[string]string{"Tailscale-User-Login": "owner@example.com", "X-Forwarded-For": "100.64.0.9"}, 200},
		{"someone else on the tailnet", ts, map[string]string{"Tailscale-User-Login": "guest@example.com", "X-Forwarded-For": "100.64.0.9"}, 403},
		{"tagged device without identity", ts, map[string]string{"X-Forwarded-For": "100.64.0.9"}, 403},
		{"forwarded from the tailnet with a local Host", "", map[string]string{"X-Forwarded-For": "100.64.0.9"}, 403},
	} {
		t.Run(c.name, func(t *testing.T) {
			if got := h.status(c.host, c.headers); got != c.want {
				t.Fatalf("status %d, want %d", got, c.want)
			}
		})
	}
}

func TestTailnetUsersOverride(t *testing.T) {
	t.Setenv("POLYFORK_TAILNET_USERS", "a@example.com, B@example.com")
	g := tailnetGate{lookup: func() string { t.Fatal("lookup should not run"); return "" }}
	if u := g.users(); !u["a@example.com"] || !u["b@example.com"] || len(u) != 2 {
		t.Fatal(u)
	}
}

func TestOwnerFromStatus(t *testing.T) {
	raw := []byte(`{"Self":{"UserID":6759813409250047},"User":{"6759813409250047":{"LoginName":"me@example.com"},"1":{"LoginName":"x@example.com"}}}`)
	if got := ownerFromStatus(raw); got != "me@example.com" {
		t.Fatal(got)
	}
	if ownerFromStatus([]byte("not json")) != "" {
		t.Fatal("bad status should give no owner")
	}
}
