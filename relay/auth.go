package main

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	// accountCookieName is the first-party HttpOnly cookie holding the signed
	// anonymous account ID.
	accountCookieName = "pq_account"
	// accountCookieMaxAgeSec is 400 days, the browser maximum, refreshed on
	// every visit.
	accountCookieMaxAgeSec = 400 * 24 * 60 * 60
	// accountIDBytes is 128 random bits, hex-encoded into 32 characters.
	accountIDBytes = 16
	// ticketTTL is how long a WebTransport connect ticket stays valid after
	// GET /api/me issues it.
	ticketTTL = 30 * time.Second

	// Domain separation prefixes so a cookie cannot pass as a ticket or vice
	// versa.
	accountPrefix = "account:"
	ticketPrefix  = "ticket:"

	// Per-IP anonymous minting limit: a short burst plus a steady refill.
	mintBurst  = 10
	mintRefill = 6 * time.Second
)

// signer mints and verifies HMAC-SHA256 signed account cookies and
// short-lived WebTransport connect tickets.
type signer struct {
	key []byte
}

func newSigner(secret []byte) *signer {
	cp := make([]byte, len(secret))
	copy(cp, secret)
	return &signer{key: cp}
}

func (s *signer) mintAccount() (accountID, cookieValue string, err error) {
	var raw [accountIDBytes]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", "", err
	}
	id := hex.EncodeToString(raw[:])
	return id, s.signAccount(id), nil
}

func (s *signer) signAccount(accountID string) string {
	return accountID + "." + s.mac(accountPrefix+accountID)
}

func (s *signer) verifyAccount(value string) (string, bool) {
	id, sig, ok := strings.Cut(value, ".")
	if !ok || id == "" || sig == "" || strings.Contains(sig, ".") {
		return "", false
	}
	if !s.validMAC(accountPrefix+id, sig) {
		return "", false
	}
	return id, true
}

func (s *signer) signTicket(accountID string, now time.Time) string {
	exp := strconv.FormatInt(now.Add(ticketTTL).Unix(), 10)
	payload := accountID + "." + exp
	return payload + "." + s.mac(ticketPrefix+accountID+":"+exp)
}

func (s *signer) verifyTicket(value string, now time.Time) (string, bool) {
	parts := strings.Split(value, ".")
	if len(parts) != 3 || parts[0] == "" || len(parts[0]) > maxIdentityBytes || parts[1] == "" || parts[2] == "" {
		return "", false
	}
	exp, err := strconv.ParseInt(parts[1], 10, 64)
	if err != nil || now.Unix() > exp {
		return "", false
	}
	if !s.validMAC(ticketPrefix+parts[0]+":"+parts[1], parts[2]) {
		return "", false
	}
	return parts[0], true
}

func (s *signer) mac(message string) string {
	h := hmac.New(sha256.New, s.key)
	_, _ = h.Write([]byte(message))
	return base64.RawURLEncoding.EncodeToString(h.Sum(nil))
}

func (s *signer) validMAC(message, encoded string) bool {
	got, err := base64.RawURLEncoding.DecodeString(encoded)
	if err != nil {
		return false
	}
	h := hmac.New(sha256.New, s.key)
	_, _ = h.Write([]byte(message))
	return hmac.Equal(got, h.Sum(nil))
}

// mintLimiter caps how fast one IP can mint new anonymous accounts.
type mintLimiter struct {
	mu      sync.Mutex
	burst   float64
	refill  time.Duration
	buckets map[string]*ipBucket
}

type ipBucket struct {
	tokens float64
	last   time.Time
}

func newMintLimiter(burst int, refill time.Duration) *mintLimiter {
	return &mintLimiter{
		burst:   float64(burst),
		refill:  refill,
		buckets: map[string]*ipBucket{},
	}
}

func (l *mintLimiter) allow(ip string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	b, ok := l.buckets[ip]
	if !ok {
		l.buckets[ip] = &ipBucket{tokens: l.burst - 1, last: now}
		return true
	}
	elapsed := now.Sub(b.last)
	if elapsed > 0 {
		b.tokens = min(l.burst, b.tokens+float64(elapsed)/float64(l.refill))
		b.last = now
	}
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}
