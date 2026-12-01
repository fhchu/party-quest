// Command relay is the game's one public server. Godot can't serve
// WebTransport, so the relay accepts browsers on UDP and opens one framed TCP
// connection per player to the game server. On TCP, at the same address, it
// serves the web export.
//
// Certificates: -domain gets one from Let's Encrypt; -cert and -key load one;
// with neither it makes a self-signed one, which browsers accept only by
// hash, serves the hash at http://<addr>/cert-hash, and serves TCP as plain
// HTTP for local testing.
package main

import (
	"crypto/tls"
	"errors"
	"flag"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"time"

	"github.com/quic-go/quic-go"
	"github.com/quic-go/quic-go/http3"
	"github.com/quic-go/webtransport-go"
)

const (
	// gamePath is where game traffic connects.
	gamePath = "/game"
	// restartedMsg is logged when a start follows a crash in the same
	// container.
	restartedMsg = "restarted in the same container: the last start exited"
)

func main() {
	addr := flag.String("addr", ":9080", "listen address: WebTransport on UDP, the web side on TCP")
	game := flag.String("game", "127.0.0.1:9081", "the game server's address (TCP)")
	domain := flag.String("domain", "", "get a Let's Encrypt certificate for this name; needs TCP 80 and 443 reachable from the internet")
	acmeCache := flag.String("acme-cache", "acme-cache", "with -domain: directory that keeps the certificate across restarts")
	httpAddr := flag.String("http", ":80", "with -domain: plain HTTP address for redirects and Let's Encrypt's checks")
	certFile := flag.String("cert", "", "TLS certificate file")
	keyFile := flag.String("key", "", "TLS key file")
	static := flag.String("static", "", "serve this directory on TCP: the compressed web export deploy/export-web.sh writes")
	backend := flag.String("backend", "", "backend base URL for GET /api/me and readiness checks, such as http://backend:8080")
	authSecret := flag.String("auth-secret", "", "secret for signing account cookies and connect tickets (or set AUTH_SECRET)")
	startMarker := flag.String("start-marker", "", "file created on first start in a container, so a later start logs a restart")
	var origins originList
	flag.Var(&origins, "origin", "a page origin allowed to open the game connection, such as https://lelize.com; repeatable (default: pages on this machine only)")
	flag.Parse()

	if *startMarker != "" {
		restarted, err := noteStart(*startMarker)
		if err != nil {
			log.Fatalf("start marker: %v", err)
		}
		if restarted {
			log.Print(restartedMsg)
		}
	}

	c, err := loadCerts(*domain, *acmeCache, *certFile, *keyFile)
	if err != nil {
		log.Fatal(err)
	}

	originOK := checkOrigin(origins)
	var gw *gateway
	if *backend != "" {
		secret := *authSecret
		if secret == "" {
			secret = os.Getenv("AUTH_SECRET")
		}
		if secret == "" {
			log.Fatal("AUTH_SECRET or -auth-secret is required with -backend")
		}
		var devCORS func(*http.Request) bool
		if c.hash != "" {
			devCORS = originOK
		}
		gw = newGateway(*backend, newSigner([]byte(secret)), c.hash == "", devCORS)
	}

	web := webServer(*addr, webHandler(*static, c.hash, gw))
	if c.hash == "" {
		web.TLSConfig = c.tls
		go func() { log.Fatal(web.ListenAndServeTLS("", "")) }()
		log.Printf("serving https://%s", *addr)
	} else {
		go func() { log.Fatal(web.ListenAndServe()) }()
		log.Printf("serving http://%s, certificate hash at /cert-hash", *addr)
	}
	if c.acme != nil {
		// With no fallback handler, autocert redirects everything else to
		// HTTPS.
		redirect := webServer(*httpAddr, c.acme.HTTPHandler(nil))
		go func() { log.Fatal(redirect.ListenAndServe()) }()
	}

	conn, err := net.ListenPacket("udp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	log.Printf("relaying https://%s%s to %s", *addr, gamePath, *game)
	log.Fatal(newServer(c.tls, *game, originOK, gw).Serve(conn))
}

const (
	// idleTimeout is how long a silent browser is kept before it counts as
	// gone, and how long one is given to close its session after the game
	// server closes (see finish).
	idleTimeout = 3 * time.Second
	// keepAlivePeriod holds a hidden tab's connection open, since the tab
	// sends nothing. Three per idle timeout, so losing one or two doesn't drop
	// it; quic-go also caps it at half the idle timeout both ends agree on.
	keepAlivePeriod = idleTimeout / 3
	// readHeaderTimeout stops a client that sends its request headers slowly
	// from holding a TCP connection forever.
	readHeaderTimeout = 5 * time.Second
)

// sessionLimits lets each browser have 1 MiB of unread stream data at a
// time. Browsers open no streams, so no stream limits are
// advertised. Safari needs WT_INITIAL_MAX_DATA advertised: without it, it
// completes the handshake but never gets the relay's stream
// (quic-go/webtransport-go#355).
var sessionLimits = webtransport.Config{MaxIncomingData: 1 << 20}

func newServer(tlsConf *tls.Config, gameAddr string, originOK func(*http.Request) bool, gw *gateway) *webtransport.Server {
	h3 := &http3.Server{
		TLSConfig: http3.ConfigureTLSConfig(tlsConf),
		QUICConfig: &quic.Config{
			EnableDatagrams: true,
			// Required by WebTransport.
			EnableStreamResetPartialDelivery: true,
			KeepAlivePeriod:                  keepAlivePeriod,
			MaxIdleTimeout:                   idleTimeout,
		},
	}
	webtransport.ConfigureHTTP3Server(h3)
	s := &webtransport.Server{H3: h3, CheckOrigin: originOK, Config: &sessionLimits}
	limiter := newConnLimiter(maxConnections)
	mux := http.NewServeMux()
	mux.HandleFunc(gamePath, func(w http.ResponseWriter, r *http.Request) {
		accountID := "local-" + r.RemoteAddr
		if gw != nil {
			var ok bool
			accountID, ok = gw.signer.verifyTicket(r.URL.Query().Get("ticket"), time.Now())
			if !ok {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			if err := gw.backendReady(r.Context()); err != nil {
				w.WriteHeader(http.StatusServiceUnavailable)
				return
			}
		}
		if !limiter.acquire() {
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		defer limiter.release()
		sess, err := s.Upgrade(w, r)
		if err != nil {
			log.Printf("upgrade failed (origin %q): %v", r.Header.Get("Origin"), err)
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		log.Printf("%s connected", r.RemoteAddr)
		err = pipe(sess, gameAddr, accountID)
		log.Printf("%s closed: %v", r.RemoteAddr, err)
	})
	h3.Handler = mux
	return s
}

// webHandler is what the relay serves on TCP: the web export when staticDir
// is set, a self-signed certificate's hash when hash is set, and the
// allowlisted backend gateway when gw is set.
func webHandler(staticDir, hash string, gw *gateway) http.Handler {
	mux := http.NewServeMux()
	if gw != nil {
		gw.register(mux)
	}
	if staticDir != "" {
		mux.Handle("/", staticHandler(staticDir))
	}
	if hash != "" {
		mux.HandleFunc("/cert-hash", func(w http.ResponseWriter, _ *http.Request) {
			// Any origin may read it: the editor serves the game from another
			// port.
			w.Header().Set("Access-Control-Allow-Origin", "*")
			w.Header().Set("Content-Type", "text/plain")
			// A failed write means the page went away; there's no one to tell.
			_, _ = w.Write([]byte(hash))
		})
	}
	return mux
}

func webServer(addr string, h http.Handler) *http.Server {
	return &http.Server{Addr: addr, Handler: h, ReadHeaderTimeout: readHeaderTimeout}
}

// noteStart reports whether marker already exists, creating it if not. A
// container keeps its own files across a restart but a deploy makes a new
// container, so an existing marker means this start follows a crash.
func noteStart(marker string) (restarted bool, err error) {
	f, err := os.OpenFile(marker, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if errors.Is(err, fs.ErrExist) {
		return true, nil
	}
	if err != nil {
		return false, err
	}
	return false, f.Close()
}
