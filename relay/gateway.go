package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const (
	// mePath is the one browser-facing account route the relay forwards to the
	// backend.
	mePath = "/api/me"
	// backendTimeout bounds one call from the relay to the backend.
	backendTimeout = 5 * time.Second
)

// gateway is the relay's exact-allowlist HTTP proxy to the backend. Only
// registered routes reach the backend; everything else is refused.
type gateway struct {
	backendURL   string
	signer       *signer
	mint         *mintLimiter
	client       *http.Client
	secureCookie bool
	// devCORS is non-nil only in plain-HTTP local dev, so a page on another
	// loopback port can call GET /api/me with credentials.
	devCORS func(*http.Request) bool
}

func newGateway(backendURL string, s *signer, secureCookie bool, devCORS func(*http.Request) bool) *gateway {
	return &gateway{
		backendURL:   strings.TrimRight(backendURL, "/"),
		signer:       s,
		mint:         newMintLimiter(mintBurst, mintRefill),
		client:       &http.Client{Timeout: backendTimeout},
		secureCookie: secureCookie,
		devCORS:      devCORS,
	}
}

func (g *gateway) register(mux *http.ServeMux) {
	mux.HandleFunc("GET "+mePath, g.me)
}

type backendPlayer struct {
	Items map[string]int64 `json:"items"`
}

type meResponse struct {
	Items  map[string]int64 `json:"items"`
	Ticket string           `json:"ticket"`
}

func (g *gateway) me(w http.ResponseWriter, r *http.Request) {
	if g.devCORS != nil {
		if origin := r.Header.Get("Origin"); origin != "" && g.devCORS(r) {
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Set("Access-Control-Allow-Credentials", "true")
			w.Header().Set("Vary", "Origin")
		}
	}

	now := time.Now()
	var accountID, cookieValue string
	if c, err := r.Cookie(accountCookieName); err == nil {
		if id, ok := g.signer.verifyAccount(c.Value); ok {
			accountID = id
			cookieValue = c.Value
		}
	}
	if accountID == "" {
		if !g.mint.allow(clientIP(r), now) {
			http.Error(w, "too many new accounts", http.StatusTooManyRequests)
			return
		}
		var err error
		accountID, cookieValue, err = g.signer.mintAccount()
		if err != nil {
			http.Error(w, "internal error", http.StatusInternalServerError)
			return
		}
	}

	items, err := g.fetchInventory(r.Context(), accountID)
	if err != nil {
		http.Error(w, "backend unavailable", http.StatusServiceUnavailable)
		return
	}

	http.SetCookie(w, &http.Cookie{
		Name:     accountCookieName,
		Value:    cookieValue,
		Path:     "/api",
		MaxAge:   accountCookieMaxAgeSec,
		HttpOnly: true,
		Secure:   g.secureCookie,
		SameSite: http.SameSiteLaxMode,
	})
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(meResponse{
		Items:  items,
		Ticket: g.signer.signTicket(accountID, now),
	})
}

func (g *gateway) fetchInventory(ctx context.Context, accountID string) (map[string]int64, error) {
	endpoint := g.backendURL + "/players/" + url.PathEscape(accountID)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	resp, err := g.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("backend answered %s", resp.Status)
	}
	var body backendPlayer
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		return nil, err
	}
	if body.Items == nil {
		body.Items = map[string]int64{}
	}
	return body.Items, nil
}

// backendReady checks that the backend answers 200 on GET /ready.
func (g *gateway) backendReady(ctx context.Context) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, g.backendURL+"/ready", nil)
	if err != nil {
		return err
	}
	resp, err := g.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("backend ready answered %s", resp.Status)
	}
	return nil
}

func clientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}
