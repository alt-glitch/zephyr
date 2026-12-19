"""zephyr-site: serves ~/zephyr/site on :8484 (tailnet-only via the firewall;
https via `tailscale serve` once `tailscale set --operator=sidbin` is done) and records sign-off decisions from the phone.

POST /api/signoff  {"id": "...", "decision": "approve|reject|later", "note": "..."}
  -> appended to ~/zephyr/state/signoffs.jsonl, latest-per-id in signoffs.json
GET  /api/signoff  -> current decisions
"""

import json
import os
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(os.environ.get("ZEPHYR_HOME", Path.home() / "zephyr"))
SITE = ROOT / "site"
STATE = ROOT / "state"
LOG = STATE / "signoffs.jsonl"
LATEST = STATE / "signoffs.json"


def load_latest():
    try:
        return json.loads(LATEST.read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return {}


class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *a, **kw):
        super().__init__(*a, directory=str(SITE), **kw)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def _json(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.startswith("/api/signoff"):
            return self._json(200, load_latest())
        return super().do_GET()

    def do_POST(self):
        if not self.path.startswith("/api/signoff"):
            return self._json(404, {"error": "not found"})
        n = int(self.headers.get("Content-Length", "0"))
        if n > 16_384:
            return self._json(413, {"error": "too large"})
        try:
            data = json.loads(self.rfile.read(n))
        except json.JSONDecodeError:
            return self._json(400, {"error": "bad json"})
        item_id = str(data.get("id", ""))[:80]
        decision = data.get("decision")
        if not item_id or decision not in {"approve", "reject", "later"}:
            return self._json(400, {"error": "need id + decision"})
        rec = {
            "id": item_id,
            "decision": decision,
            "note": str(data.get("note", ""))[:2000],
            "at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
            "from": self.headers.get("Tailscale-User-Login", self.client_address[0]),
        }
        STATE.mkdir(parents=True, exist_ok=True)
        with LOG.open("a") as f:
            f.write(json.dumps(rec) + "\n")
        latest = load_latest()
        latest[item_id] = rec
        LATEST.write_text(json.dumps(latest, indent=2))
        return self._json(200, rec)

    def log_message(self, format, *args):  # noqa: A002 - base signature
        pass


if __name__ == "__main__":
    port = int(os.environ.get("ZEPHYR_SITE_PORT", "8484"))
    # 0.0.0.0 is safe here: the NixOS firewall only admits 8484 on the trusted
    # tailscale0 interface (it is not in allowedTCPPorts), so LAN/wifi can't reach it.
    bind = os.environ.get("ZEPHYR_SITE_BIND", "0.0.0.0")
    ThreadingHTTPServer((bind, port), Handler).serve_forever()
