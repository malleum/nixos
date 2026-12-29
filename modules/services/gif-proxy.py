"""s-comm's GIF server: GIF search for s-comm users, through Klipy.

s-comm (github:LibertyLutherMoffitt/s-comm, lib/s_comm/gifs/) asks here
instead of asking Klipy itself, for two reasons:

- The Klipy API key stays on minimus. In the app, anyone could take it out.
- Klipy never sees who searched or from where: it only ever sees minimus.
  The pictures come through here too, so the phone never talks to Klipy.

Only users of this homeserver are served. s-comm sends a Matrix OpenID
token (Authorization: Bearer ..., X-Matrix-Server: ws42.top) and Synapse
says whose it is. The token proves nothing else and can't act as the user.

  GET /trending?page=1&per_page=24
  GET /search?q=cats&page=1&per_page=24
      -> {"gifs": [{"id", "slug", "title", "preview": FILE, "gif": FILE}],
          "next_page": 2 or null}
         FILE = {"url", "width", "height", "size"}; url points at /media.
  GET /media?u=<Klipy picture>&s=<signature>
      -> the picture. Only addresses this server handed out (signed with a
         key made from the API key), so it's no open proxy.

Searches are never logged.
"""

import hashlib
import hmac
import json
import os
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("PORT", "5060"))
SERVER_NAME = os.environ.get("SERVER_NAME", "ws42.top")
SYNAPSE = os.environ.get("SYNAPSE_URL", "http://127.0.0.1:8008")
PUBLIC_URL = os.environ.get("PUBLIC_URL", "https://ws42.top/_scomm/gifs")
KLIPY_API = os.environ.get("KLIPY_API", "https://api.klipy.com/api/v1")
# Klipy wants an ID for "the user in your system". Everyone here is the same
# one to Klipy, so it can't follow a person's searches.
CUSTOMER_ID = os.environ.get("KLIPY_CUSTOMER_ID", SERVER_NAME)
SEARCHES_PER_MINUTE = int(os.environ.get("SEARCHES_PER_MINUTE", "30"))
MAX_MEDIA = 25 * 1024 * 1024
USER_AGENT = "s-comm-gif-proxy/1"

with open(os.environ["KLIPY_KEY_FILE"], encoding="utf-8") as f:
    KEY = f.read().strip()
SIGNING_KEY = hashlib.sha256(b"s-comm gif media\0" + KEY.encode()).digest()

_lock = threading.Lock()
_tokens = {}  # OpenID token -> (user ID, checked until)
_searches = {}  # user ID -> times of their recent searches


def sign(url):
    return hmac.new(SIGNING_KEY, url.encode(), hashlib.sha256).hexdigest()[:32]


def media_url(url):
    query = urllib.parse.urlencode({"u": url, "s": sign(url)})
    return f"{PUBLIC_URL}/media?{query}"


def user_for(token, server):
    """The user the OpenID token belongs to, or None."""
    if not token or server != SERVER_NAME:
        return None
    now = time.monotonic()
    with _lock:
        cached = _tokens.get(token)
        if cached and cached[1] > now:
            return cached[0]
    url = (
        f"{SYNAPSE}/_matrix/federation/v1/openid/userinfo?"
        + urllib.parse.urlencode({"access_token": token})
    )
    try:
        with urllib.request.urlopen(url, timeout=10) as response:
            user = json.load(response).get("sub")
    except (urllib.error.URLError, ValueError, OSError):
        return None
    if not isinstance(user, str) or not user.endswith(":" + SERVER_NAME):
        return None
    with _lock:
        if len(_tokens) > 2000:
            _tokens.clear()
        # Tokens last an hour; ten minutes keeps a revoked one short-lived.
        _tokens[token] = (user, now + 600)
    return user


def allowed(user):
    now = time.monotonic()
    with _lock:
        recent = [t for t in _searches.get(user, []) if t > now - 60]
        if len(recent) >= SEARCHES_PER_MINUTE:
            _searches[user] = recent
            return False
        recent.append(now)
        _searches[user] = recent
        return True


def pick(files, sizes, formats):
    for size in sizes:
        group = files.get(size)
        if not isinstance(group, dict):
            continue
        for fmt in formats:
            f = group.get(fmt)
            if isinstance(f, dict) and str(f.get("url", "")).startswith("https://"):
                return {
                    "url": media_url(f["url"]),
                    "width": f.get("width"),
                    "height": f.get("height"),
                    "size": f.get("size"),
                }
    return None


def gif_from(item):
    """One Klipy result in s-comm's shape, or None (ads, broken entries)."""
    if not isinstance(item, dict) or item.get("type") == "ad":
        return None
    files = item.get("file")
    if not isinstance(files, dict):
        return None
    preview = pick(files, ("sm", "xs", "md"), ("webp", "gif"))
    gif = pick(files, ("md", "hd", "sm"), ("gif",))
    gif_id = item.get("id") or item.get("slug")
    if not preview or not gif or gif_id is None:
        return None
    return {
        "id": str(gif_id),
        "slug": item.get("slug"),
        "title": item.get("title") or "",
        "preview": preview,
        "gif": gif,
    }


def klipy(path, params):
    query = urllib.parse.urlencode({**params, "customer_id": CUSTOMER_ID})
    url = f"{KLIPY_API}/{urllib.parse.quote(KEY, safe='')}/gifs/{path}?{query}"
    request = urllib.request.Request(
        url, headers={"User-Agent": USER_AGENT, "Accept": "application/json"}
    )
    with urllib.request.urlopen(request, timeout=15) as response:
        body = json.load(response)
    data = body.get("data") if isinstance(body, dict) else None
    if not isinstance(data, dict):
        raise ValueError("unexpected answer from Klipy")
    gifs = [g for g in map(gif_from, data.get("data") or []) if g]
    page = data.get("current_page")
    next_page = page + 1 if data.get("has_next") and isinstance(page, int) else None
    return {"gifs": gifs, "next_page": next_page}


class Handler(BaseHTTPRequestHandler):
    server_version = "s-comm-gifs"
    sys_version = ""

    def log_request(self, code="-", size="-"):
        # The path only: a search's words are nobody's business.
        path = urllib.parse.urlsplit(self.path).path
        print(f"{self.command} {path} {code}", flush=True)

    def log_message(self, fmt, *args):
        # Errors only, without the request line (it holds the search).
        print("error", args[0] if args else "", flush=True)

    def send_json(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.cors()
        self.end_headers()
        self.wfile.write(data)

    def cors(self):
        # s-comm Web runs on its own domain.
        self.send_header("Access-Control-Allow-Origin", "*")

    def do_OPTIONS(self):
        self.send_response(204)
        self.cors()
        self.send_header("Access-Control-Allow-Methods", "GET")
        self.send_header(
            "Access-Control-Allow-Headers", "Authorization, X-Matrix-Server"
        )
        self.send_header("Access-Control-Max-Age", "86400")
        self.end_headers()

    def do_GET(self):
        parts = urllib.parse.urlsplit(self.path)
        params = urllib.parse.parse_qs(parts.query)

        def param(name, default=""):
            return params.get(name, [default])[0]

        if parts.path == "/media":
            return self.media(param("u"), param("s"))
        if parts.path not in ("/search", "/trending"):
            return self.send_json(404, {"error": "not found"})

        auth = self.headers.get("Authorization", "")
        token = auth[7:] if auth.startswith("Bearer ") else ""
        user = user_for(token, self.headers.get("X-Matrix-Server", ""))
        if user is None:
            return self.send_json(401, {"error": "unknown token"})
        if not allowed(user):
            return self.send_json(429, {"error": "too many searches"})

        try:
            page = max(1, min(int(param("page", "1")), 100))
            per_page = max(8, min(int(param("per_page", "24")), 50))
        except ValueError:
            return self.send_json(400, {"error": "bad page"})
        query = {"page": page, "per_page": per_page}
        if parts.path == "/search":
            q = param("q").strip()[:100]
            if not q:
                return self.send_json(400, {"error": "empty search"})
            query["q"] = q
        try:
            self.send_json(200, klipy(parts.path[1:], query))
        except urllib.error.HTTPError as e:
            print(f"Klipy answered {e.code}", flush=True)
            self.send_json(502, {"error": f"Klipy answered {e.code}"})
        except (urllib.error.URLError, ValueError, OSError) as e:
            print(f"Klipy failed: {type(e).__name__}", flush=True)
            self.send_json(502, {"error": "Klipy can't be reached"})

    def media(self, url, signature):
        if not url.startswith("https://") or not hmac.compare_digest(
            sign(url), signature
        ):
            return self.send_json(403, {"error": "not a picture from here"})
        request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                kind = response.headers.get("Content-Type", "")
                length = int(response.headers.get("Content-Length") or 0)
                if not kind.startswith(("image/", "video/")) or length > MAX_MEDIA:
                    return self.send_json(502, {"error": "not a picture"})
                data = response.read(MAX_MEDIA + 1)
        except (urllib.error.URLError, ValueError, OSError):
            return self.send_json(502, {"error": "picture can't be loaded"})
        if len(data) > MAX_MEDIA:
            return self.send_json(502, {"error": "picture too big"})
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "public, max-age=604800, immutable")
        self.cors()
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    server.daemon_threads = True
    print(f"s-comm GIF server on 127.0.0.1:{PORT}", flush=True)
    server.serve_forever()
