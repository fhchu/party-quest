package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func fakeBackend(t *testing.T, itemsByAccount map[string]map[string]int64, seenPaths *[]string) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if seenPaths != nil {
			*seenPaths = append(*seenPaths, r.Method+" "+r.URL.Path)
		}
		if r.URL.Path == "/ready" {
			w.WriteHeader(http.StatusOK)
			return
		}
		if id, ok := strings.CutPrefix(r.URL.Path, "/players/"); ok && r.Method == http.MethodGet {
			its := itemsByAccount[id]
			if its == nil {
				its = map[string]int64{}
			}
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(backendPlayer{Items: its})
			return
		}
		http.NotFound(w, r)
	}))
	t.Cleanup(srv.Close)
	return srv
}

func TestGatewayMeMintsCookieAndReusesIt(t *testing.T) {
	items := map[string]map[string]int64{}
	backend := fakeBackend(t, items, nil)
	s := newSigner([]byte("gateway-secret"))
	h := webHandler("", "", newGateway(backend.URL, s, true, nil))

	var cookie *http.Cookie
	var firstID string
	t.Run("first visit mints cookie and returns ticket", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, mePath, nil)
		req.RemoteAddr = "203.0.113.1:5000"
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200", rec.Code)
		}
		for _, c := range rec.Result().Cookies() {
			if c.Name == accountCookieName {
				cookie = c
			}
		}
		if cookie == nil || !cookie.HttpOnly || !cookie.Secure || cookie.SameSite != http.SameSiteLaxMode {
			t.Fatalf("cookie = %+v, want HttpOnly Secure SameSite=Lax %s", cookie, accountCookieName)
		}
		id, ok := s.verifyAccount(cookie.Value)
		if !ok {
			t.Fatalf("minted cookie did not verify")
		}
		firstID = id

		var body meResponse
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatalf("decode: %v", err)
		}
		ticketID, ok := s.verifyTicket(body.Ticket, time.Now())
		if !ok || ticketID != firstID {
			t.Fatalf("ticket verified as (%q, %v), want (%q, true)", ticketID, ok, firstID)
		}
	})

	t.Run("returning visit reuses account and returns inventory", func(t *testing.T) {
		items[firstID] = map[string]int64{"gold": 5}
		req := httptest.NewRequest(http.MethodGet, mePath, nil)
		req.RemoteAddr = "203.0.113.1:5001"
		req.AddCookie(cookie)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200", rec.Code)
		}
		var body meResponse
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatalf("decode: %v", err)
		}
		if body.Items["gold"] != 5 {
			t.Fatalf("gold = %d, want 5", body.Items["gold"])
		}
	})
}

func TestGatewayRefusesNonAllowlistedRoutes(t *testing.T) {
	var seen []string
	backend := fakeBackend(t, nil, &seen)
	h := webHandler("", "", newGateway(backend.URL, newSigner([]byte("gateway-secret")), true, nil))

	for _, tc := range []struct{ method, path string }{
		{http.MethodPost, "/runs"},
		{http.MethodPost, "/api/runs"},
		{http.MethodGet, "/players/someone"},
		{http.MethodGet, "/ready"},
	} {
		req := httptest.NewRequest(tc.method, tc.path, nil)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != http.StatusNotFound {
			t.Errorf("%s %s: status = %d, want 404", tc.method, tc.path, rec.Code)
		}
	}
	if len(seen) != 0 {
		t.Fatalf("backend received %v, want nothing", seen)
	}
}

func TestGatewayReturns503WhenBackendIsDown(t *testing.T) {
	backend := fakeBackend(t, nil, nil)
	backend.Close()
	gw := newGateway(backend.URL, newSigner([]byte("gateway-secret")), true, nil)
	h := webHandler("", "", gw)

	t.Run("/api/me answers 503 without setting cookie", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, mePath, nil)
		req.RemoteAddr = "203.0.113.2:5000"
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != http.StatusServiceUnavailable {
			t.Fatalf("status = %d, want 503", rec.Code)
		}
		if len(rec.Result().Cookies()) != 0 {
			t.Fatalf("cookies = %v, want none on 503", rec.Result().Cookies())
		}
	})
	t.Run("backendReady fails", func(t *testing.T) {
		if err := gw.backendReady(context.Background()); err == nil {
			t.Fatal("backendReady succeeded with backend down")
		}
	})
}

func TestGatewayRateLimitsNewAnonymousMints(t *testing.T) {
	backend := fakeBackend(t, nil, nil)
	gw := newGateway(backend.URL, newSigner([]byte("gateway-secret")), true, nil)
	gw.mint = newMintLimiter(1, time.Hour)
	h := webHandler("", "", gw)

	first := httptest.NewRecorder()
	req1 := httptest.NewRequest(http.MethodGet, mePath, nil)
	req1.RemoteAddr = "203.0.113.9:5000"
	h.ServeHTTP(first, req1)
	if first.Code != http.StatusOK {
		t.Fatalf("first status = %d, want 200", first.Code)
	}

	second := httptest.NewRecorder()
	req2 := httptest.NewRequest(http.MethodGet, mePath, nil)
	req2.RemoteAddr = "203.0.113.9:5001"
	h.ServeHTTP(second, req2)
	if second.Code != http.StatusTooManyRequests {
		t.Fatalf("second status = %d, want 429", second.Code)
	}
}

func TestConnLimiterCapsActiveConnections(t *testing.T) {
	l := newConnLimiter(2)
	if !l.acquire() {
		t.Fatal("first acquire should succeed")
	}
	if !l.acquire() {
		t.Fatal("second acquire should succeed")
	}
	if l.acquire() {
		t.Fatal("third acquire should fail at cap")
	}
	l.release()
	if !l.acquire() {
		t.Fatal("acquire after release should succeed")
	}
}
