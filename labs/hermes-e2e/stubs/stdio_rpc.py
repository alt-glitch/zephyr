#!/usr/bin/env python3
"""Drive a newline-delimited JSON-RPC stdio server (MCP, ACP, tui_gateway).

  stdio-rpc [--timeout S] [--expect SUBSTR] [--wait-first] REQUESTS.jsonl -- CMD [ARGS...]

Sends each JSON line of REQUESTS.jsonl. A request with an "id" blocks until the
response with that id arrives; "$SESSION" in later requests is replaced by the
first result.sessionId seen. --wait-first waits for one unsolicited line (e.g.
tui_gateway's gateway.ready event) before sending anything. With --expect, keeps
reading until some output line contains SUBSTR. Every received line is echoed.
Exit 0 on success, 1 on error response / timeout / server exit.
"""
import json
import os
import queue
import subprocess
import sys
import threading
import time


def main():
    a = sys.argv[1:]
    timeout, expect, wait_first = 60.0, None, False
    while a and a[0].startswith("--") and a[0] != "--":
        flag = a.pop(0)
        if flag == "--timeout":
            timeout = float(a.pop(0))
        elif flag == "--expect":
            expect = a.pop(0)
        elif flag == "--wait-first":
            wait_first = True
    reqfile = a.pop(0)
    assert a.pop(0) == "--", "missing -- before command"
    reqs = [ln for ln in open(reqfile).read().splitlines() if ln.strip()]

    p = subprocess.Popen(a, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=sys.stderr,
                         text=True, bufsize=1, env=os.environ.copy())
    q = queue.Queue()
    threading.Thread(target=lambda: [q.put(ln) for ln in p.stdout] + [q.put(None)], daemon=True).start()
    deadline = time.time() + timeout
    seen_expect = [False]
    session = [None]

    def read_one():
        left = deadline - time.time()
        if left <= 0:
            raise TimeoutError("timeout")
        ln = q.get(timeout=left)
        if ln is None:
            raise EOFError(f"server exited rc={p.poll()}")
        ln = ln.rstrip("\n")
        print("<<< " + ln[:2000], flush=True)
        if expect and expect in ln:
            seen_expect[0] = True
        try:
            msg = json.loads(ln)
        except Exception:
            return None
        if isinstance(msg, dict) and isinstance(msg.get("result"), dict) and msg["result"].get("sessionId") and not session[0]:
            session[0] = msg["result"]["sessionId"]
        return msg

    try:
        if wait_first:
            read_one()
        for raw in reqs:
            if session[0]:
                raw = raw.replace("$SESSION", session[0])
            print(">>> " + raw, flush=True)
            p.stdin.write(raw + "\n")
            p.stdin.flush()
            rid = json.loads(raw).get("id")
            if rid is None:
                continue
            while True:
                msg = read_one()
                if isinstance(msg, dict) and msg.get("id") == rid and ("result" in msg or "error" in msg):
                    if "error" in msg:
                        print(f"error response to id={rid}", file=sys.stderr)
                        return 1
                    break
        while expect and not seen_expect[0]:
            read_one()
        print("STDIO-RPC OK", flush=True)
        return 0
    except (TimeoutError, queue.Empty):
        print("timed out", file=sys.stderr)
        return 1
    except EOFError as e:
        print(str(e), file=sys.stderr)
        return 1
    finally:
        try:
            p.stdin.close()
        except Exception:
            pass
        try:
            p.wait(timeout=5)
        except Exception:
            p.kill()


if __name__ == "__main__":
    sys.exit(main())
