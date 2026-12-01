package main

import (
	"testing"
	"time"
)

func TestSignerAccountRoundTripAndTamperRejection(t *testing.T) {
	s := newSigner([]byte("test-secret-key"))
	id, cookie, err := s.mintAccount()
	if err != nil {
		t.Fatal(err)
	}
	t.Run("valid cookie verifies", func(t *testing.T) {
		got, ok := s.verifyAccount(cookie)
		if !ok || got != id {
			t.Fatalf("verifyAccount = (%q, %v), want (%q, true)", got, ok, id)
		}
	})
	t.Run("tampered signature is rejected", func(t *testing.T) {
		if _, ok := s.verifyAccount(cookie + "x"); ok {
			t.Fatal("tampered cookie verified, want rejected")
		}
	})
	t.Run("other secret is rejected", func(t *testing.T) {
		other := newSigner([]byte("different-secret"))
		if _, ok := other.verifyAccount(cookie); ok {
			t.Fatal("cookie verified under wrong secret, want rejected")
		}
	})
	t.Run("cookie cannot verify as ticket", func(t *testing.T) {
		if _, ok := s.verifyTicket(cookie, time.Now()); ok {
			t.Fatal("cookie verified as ticket, want rejected")
		}
	})
}

func TestSignerTicketRoundTripExpiryAndDomainSeparation(t *testing.T) {
	s := newSigner([]byte("test-secret-key"))
	now := time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)
	ticket := s.signTicket("acct-1", now)

	t.Run("valid before expiry", func(t *testing.T) {
		got, ok := s.verifyTicket(ticket, now.Add(ticketTTL))
		if !ok || got != "acct-1" {
			t.Fatalf("verifyTicket = (%q, %v), want (acct-1, true)", got, ok)
		}
	})
	t.Run("expired after TTL", func(t *testing.T) {
		if _, ok := s.verifyTicket(ticket, now.Add(ticketTTL+time.Second)); ok {
			t.Fatal("expired ticket verified, want rejected")
		}
	})
	t.Run("ticket cannot verify as cookie", func(t *testing.T) {
		if _, ok := s.verifyAccount(ticket); ok {
			t.Fatal("ticket verified as cookie, want rejected")
		}
	})
}

func TestMintLimiterCapsBurstAndRefills(t *testing.T) {
	l := newMintLimiter(2, 5*time.Second)
	now := time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)

	t.Run("allows up to burst then blocks", func(t *testing.T) {
		if !l.allow("1.2.3.4", now) {
			t.Fatal("first mint should be allowed")
		}
		if !l.allow("1.2.3.4", now) {
			t.Fatal("second mint should be allowed")
		}
		if l.allow("1.2.3.4", now) {
			t.Fatal("third mint in same instant should be blocked")
		}
	})
	t.Run("other IP is unaffected", func(t *testing.T) {
		if !l.allow("5.6.7.8", now) {
			t.Fatal("other IP should be allowed")
		}
	})
	t.Run("refills after interval", func(t *testing.T) {
		if !l.allow("1.2.3.4", now.Add(5*time.Second)) {
			t.Fatal("mint after refill interval should be allowed")
		}
	})
}
