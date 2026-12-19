"""Local pub.dev forwarding proxy (v2: retries + concurrency cap + disk cache).

Why this exists: on this machine the Dart VM cannot open outbound sockets
(errno 10060 / 10057 on every connect, loopback works, other runtimes reach
the internet fine). Dart *can* reach 127.0.0.1, so we front pub.dev locally.

Dart calls:
    PUB_HOSTED_URL=http://127.0.0.1:8081 dart pub get

Design notes:
  * The upstream registry rate-limits parallel metadata requests, so cap
    concurrency with a semaphore and retry 429/5xx with backoff.
  * Metadata JSON is rewritten so `archive_url` also points back at us,
    otherwise the tarball download would go straight to pub.dev and hang.
  * Responses are cached on disk for CACHE_TTL seconds; a pub resolve walks
    the same package several times and the registry dislikes the repeats.
"""

import hashlib
import http.server
import json
import os
import socketserver
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request

UPSTREAM = "https://pub.dev"
LOCAL = "http://127.0.0.1:8081"
CACHE_DIR = os.path.join(tempfile.gettempdir(), "pubproxy-cache")
CACHE_TTL = 600
MAX_PARALLEL = 4
TIMEOUT = 60
RETRIES = 5
RETRYABLE = {408, 425, 429, 500, 502, 503, 504}

SEM = threading.Semaphore(MAX_PARALLEL)
os.makedirs(CACHE_DIR, exist_ok=True)


def cache_path(path):
    digest = hashlib.sha1(path.encode()).hexdigest()
    return os.path.join(CACHE_DIR, digest)


def fetch(path):
    """Return (status, body) for an upstream path, using cache and retries."""
    cached = cache_path(path)
    if os.path.exists(cached) and time.time() - os.path.getmtime(cached) < CACHE_TTL:
        with open(cached, "rb") as handle:
            return 200, handle.read()

    url = UPSTREAM + path
    last_error = "unknown"
    for attempt in range(RETRIES):
        try:
            with SEM:
                request = urllib.request.Request(
                    url, headers={"User-Agent": "pub-proxy/2.0", "Accept": "*/*"}
                )
                with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
                    body = response.read()
                    with open(cached, "wb") as handle:
                        handle.write(body)
                    return 200, body
        except urllib.error.HTTPError as exc:
            body = exc.read()
            if exc.code in RETRYABLE and attempt < RETRIES - 1:
                last_error = "HTTP %d" % exc.code
                time.sleep(1.5 * (attempt + 1))
                continue
            return exc.code, body
        except Exception as exc:  # socket reset, TLS hiccup, timeout
            last_error = "%s: %s" % (type(exc).__name__, exc)
            time.sleep(1.5 * (attempt + 1))
    return 502, json.dumps({"error": last_error}).encode()


def rewrite(node):
    """Point every pub.dev archive URL back at this proxy."""
    if isinstance(node, dict):
        for key, value in list(node.items()):
            if key == "archive_url" and isinstance(value, str) and "pub.dev" in value:
                node[key] = LOCAL + value.split("pub.dev", 1)[-1]
            else:
                rewrite(value)
    elif isinstance(node, list):
        for item in node:
            rewrite(item)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        sys.stderr.write("[proxy] %s %s\n" % (self.command, fmt % args))
        sys.stderr.flush()

    def _reply(self, code, body, content_type):
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except Exception:
            pass  # dart closed the socket early

    def do_GET(self):
        path = self.path
        if path == "/healthz":
            self._reply(200, b'{"ok":true}', "application/json")
            return

        status, body = fetch(path)
        if status != 200:
            self._reply(status, body, "application/json")
            return

        if path.startswith("/api/archives/"):
            self._reply(200, body, "application/octet-stream")
            return

        try:
            document = json.loads(body)
            rewrite(document)
            body = json.dumps(document).encode()
        except Exception:
            pass
        self._reply(200, body, "application/json")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True
    request_queue_size = 128


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8081
    with Server(("127.0.0.1", port), Handler) as httpd:
        print("pub proxy v2 on http://127.0.0.1:%d -> %s" % (port, UPSTREAM), flush=True)
        httpd.serve_forever()
