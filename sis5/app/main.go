// sis5-hello: a small HTTP service used to check that the VMs created by
// OpenTofu can pull and run an image from Docker Hub.
package main

import (
	"encoding/json"
	"log"
	"net/http"
	"os"
	"sync/atomic"
	"time"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

type info struct {
	App      string `json:"app"`
	Version  string `json:"version"`
	Hostname string `json:"hostname"`
	Node     string `json:"node"`
	Uptime   string `json:"uptime"`
	Requests uint64 `json:"requests"`
}

func main() {
	addr := getenv("LISTEN_ADDR", ":8080")
	node := getenv("NODE_NAME", "unknown")
	host, _ := os.Hostname()
	start := time.Now()
	var requests atomic.Uint64

	mux := http.NewServeMux()
	mux.HandleFunc("GET /", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(info{
			App:      "sis5-hello",
			Version:  version,
			Hostname: host,
			Node:     node,
			Uptime:   time.Since(start).Round(time.Second).String(),
			Requests: requests.Add(1),
		})
	})
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("ok\n"))
	})

	srv := &http.Server{Addr: addr, Handler: logRequests(mux), ReadHeaderTimeout: 5 * time.Second}
	log.Printf("sis5-hello %s listening on %s (node %s)", version, addr, node)
	log.Fatal(srv.ListenAndServe())
}

func logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		log.Printf("%s %s %s", r.RemoteAddr, r.Method, r.URL.Path)
		next.ServeHTTP(w, r)
	})
}

func getenv(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}
