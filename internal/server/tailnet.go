package server

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"os"
	"os/exec"
	"strings"
	"sync"
	"time"

	"github.com/labstack/echo/v4"
)

// The server listens on 127.0.0.1 only. An iPhone reaches it through
// `tailscale serve`, which proxies from the tailnet to that loopback port, so a
// proxied request also arrives from 127.0.0.1. tailscaled replaces any
// client-sent Tailscale-User-Login and X-Forwarded-For with the real tailnet
// identity and address, which is what this gate trusts:
//
//   - a request is remote when its Host is not a local name or its
//     X-Forwarded-For carries a non-loopback address;
//   - a remote request is let through only for an allowed tailnet login: the
//     login that runs Tailscale on this Mac, or POLYFORK_TAILNET_USERS
//     (comma separated) when set.
//
// It also refuses DNS-rebinding pages, whose Host is a foreign name.
type tailnetGate struct {
	once    sync.Once
	allowed map[string]bool
	// lookup reports the login that owns this machine's Tailscale; tests replace it.
	lookup func() string
}

var localHosts = map[string]bool{"127.0.0.1": true, "localhost": true, "::1": true, "polyfork.localhost": true, "polyfork-dev.localhost": true}

func isRemoteRequest(r *http.Request) bool {
	host := r.Host
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	if !localHosts[strings.ToLower(strings.Trim(host, "[]"))] {
		return true
	}
	for _, part := range strings.Split(r.Header.Get("X-Forwarded-For"), ",") {
		if ip := net.ParseIP(strings.TrimSpace(part)); ip != nil && !ip.IsLoopback() {
			return true
		}
	}
	return false
}

func (g *tailnetGate) users() map[string]bool {
	g.once.Do(func() {
		g.allowed = map[string]bool{}
		if v := os.Getenv("POLYFORK_TAILNET_USERS"); v != "" {
			for _, u := range strings.Split(v, ",") {
				if u = strings.ToLower(strings.TrimSpace(u)); u != "" {
					g.allowed[u] = true
				}
			}
			return
		}
		lookup := g.lookup
		if lookup == nil {
			lookup = tailscaleOwner
		}
		if u := strings.ToLower(lookup()); u != "" {
			g.allowed[u] = true
		}
	})
	return g.allowed
}

func (g *tailnetGate) middleware(next echo.HandlerFunc) echo.HandlerFunc {
	return func(c echo.Context) error {
		r := c.Request()
		if !isRemoteRequest(r) {
			return next(c)
		}
		login := strings.ToLower(strings.TrimSpace(r.Header.Get("Tailscale-User-Login")))
		if login == "" || !g.users()[login] {
			return fail(c, http.StatusForbidden, "只允许本机 Tailscale 账号的设备访问")
		}
		return next(c)
	}
}

// tailscaleOwner asks the local Tailscale which login owns this machine. A
// Finder-launched app has no terminal PATH, so the usual install paths are tried.
func tailscaleOwner() string {
	for _, bin := range []string{"tailscale", "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"} {
		path, err := exec.LookPath(bin)
		if err != nil {
			continue
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		out, err := exec.CommandContext(ctx, path, "status", "--json").Output()
		cancel()
		if err != nil {
			continue
		}
		if login := ownerFromStatus(out); login != "" {
			return login
		}
	}
	return ""
}

func ownerFromStatus(raw []byte) string {
	var st struct {
		Self struct {
			UserID json.Number `json:"UserID"`
		} `json:"Self"`
		User map[string]struct {
			LoginName string `json:"LoginName"`
		} `json:"User"`
	}
	if json.Unmarshal(raw, &st) != nil {
		return ""
	}
	return st.User[st.Self.UserID.String()].LoginName
}
