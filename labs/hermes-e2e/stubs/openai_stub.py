#!/usr/bin/env python3
"""Tiny OpenAI-compatible LLM stub for Hermes e2e tests.

Stdlib only. Answers every chat completion with a canned reply so the whole
gateway -> agent -> provider -> gateway loop can run offline and deterministically.

  GET  /v1/models                -> one model, large context_length
  POST /v1/chat/completions      -> canned reply (JSON or SSE when "stream": true)
  GET  /_stub/requests           -> JSON list of received request bodies (for assertions)

Env: STUB_HOST (127.0.0.1), STUB_PORT (8000), STUB_REPLY, STUB_MODEL.
"""
import json
import os
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = os.environ.get("STUB_HOST", "127.0.0.1")
PORT = int(os.environ.get("STUB_PORT", "8000"))
REPLY = os.environ.get("STUB_REPLY", "LAB-STUB-REPLY: pong from the fake LLM")
MODEL = os.environ.get("STUB_MODEL", "lab-stub")
CTX = 262144

_lock = threading.Lock()
_requests = []


def _last_user_text(body):
    for msg in reversed(body.get("messages") or []):
        if msg.get("role") == "user":
            c = msg.get("content")
            if isinstance(c, list):
                c = " ".join(p.get("text", "") for p in c if isinstance(p, dict))
            return str(c or "")
    return ""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):  # journald-friendly one-liners
        print("stub: " + fmt % args, flush=True)

    def _json(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0].rstrip("/")
        if path in ("/v1/models", "/models"):
            return self._json(200, {"object": "list", "data": [{
                "id": MODEL, "object": "model", "owned_by": "lab",
                "context_length": CTX, "max_model_len": CTX,
            }]})
        if path.startswith("/v1/models/"):
            return self._json(200, {"id": MODEL, "object": "model", "context_length": CTX})
        if path == "/_stub/requests":
            with _lock:
                return self._json(200, list(_requests))
        if path in ("", "/health", "/_stub/health"):
            return self._json(200, {"ok": True})
        return self._json(404, {"error": {"message": "not found: " + path}})

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except Exception:
            body = {}
        path = self.path.split("?")[0].rstrip("/")
        if not path.endswith("/chat/completions"):
            return self._json(404, {"error": {"message": "unsupported: " + path}})
        user_text = _last_user_text(body)
        with _lock:
            _requests.append({"ts": time.time(), "model": body.get("model"),
                              "stream": bool(body.get("stream")), "user": user_text[:500]})
        print(f"stub: chat.completions stream={bool(body.get('stream'))} user={user_text[:120]!r}", flush=True)
        cid = "chatcmpl-" + uuid.uuid4().hex[:12]
        created = int(time.time())
        usage = {"prompt_tokens": 10, "completion_tokens": 8, "total_tokens": 18}
        if body.get("stream"):
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "close")
            self.end_headers()

            def chunk(delta, finish=None, with_usage=False):
                obj = {"id": cid, "object": "chat.completion.chunk", "created": created,
                       "model": body.get("model") or MODEL,
                       "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
                if with_usage:
                    obj["usage"] = usage
                self.wfile.write(b"data: " + json.dumps(obj).encode() + b"\n\n")
                self.wfile.flush()

            chunk({"role": "assistant", "content": ""})
            chunk({"content": REPLY})
            chunk({}, finish="stop", with_usage=True)
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
            self.close_connection = True
            return
        return self._json(200, {
            "id": cid, "object": "chat.completion", "created": created,
            "model": body.get("model") or MODEL,
            "choices": [{"index": 0, "finish_reason": "stop",
                         "message": {"role": "assistant", "content": REPLY}}],
            "usage": usage,
        })


if __name__ == "__main__":
    print(f"stub: listening on {HOST}:{PORT}", flush=True)
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
