#!/usr/bin/env python3
"""Drive a Matrix DM against the Hermes bot, stdlib only.

  matrix_dm.py register <user> <password>
  matrix_dm.py dm <user> <password> <bot_mxid> <message> <expect_substring> [timeout_s]

`dm` logs in, creates a direct room inviting the bot, waits for the bot to
join, sends <message>, then polls /messages until an m.room.message from the
bot contains <expect_substring>. Exit 0 on success, 1 on timeout.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

HS = os.environ.get("MATRIX_HS", "http://127.0.0.1:8008")


def call(method, path, body=None, token=None, ok=(200,)):
    req = urllib.request.Request(HS + path, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        data = e.read()
        try:
            return e.code, json.loads(data)
        except Exception:
            return e.code, {"raw": data.decode(errors="replace")}


def register(user, pw):
    code, resp = call("POST", "/_matrix/client/v3/register",
                      {"username": user, "password": pw, "auth": {"type": "m.login.dummy"},
                       "inhibit_login": True})
    if code == 200:
        print(f"registered @{user}")
        return 0
    if resp.get("errcode") == "M_USER_IN_USE":
        print(f"@{user} already exists")
        return 0
    print(f"register failed: {code} {resp}", file=sys.stderr)
    return 1


def login(user, pw):
    code, resp = call("POST", "/_matrix/client/v3/login",
                      {"type": "m.login.password",
                       "identifier": {"type": "m.id.user", "user": user}, "password": pw})
    if code != 200:
        raise SystemExit(f"login failed: {code} {resp}")
    return resp["access_token"], resp["user_id"]


def dm(user, pw, bot, message, expect, timeout=120):
    token, me = login(user, pw)
    code, resp = call("POST", "/_matrix/client/v3/createRoom",
                      {"invite": [bot], "is_direct": True, "preset": "trusted_private_chat"},
                      token=token)
    if code != 200:
        raise SystemExit(f"createRoom failed: {code} {resp}")
    room = resp["room_id"]
    rq = urllib.parse.quote(room)
    print(f"room {room} created, invited {bot}")
    deadline = time.time() + timeout
    while time.time() < deadline:
        code, members = call("GET", f"/_matrix/client/v3/rooms/{rq}/joined_members", token=token)
        if code == 200 and bot in (members.get("joined") or {}):
            print(f"{bot} joined")
            break
        time.sleep(1)
    else:
        raise SystemExit(f"bot never joined {room}")
    time.sleep(2)  # let the bot's sync loop settle past the join before we talk
    txn = str(int(time.time() * 1000))
    code, resp = call("PUT", f"/_matrix/client/v3/rooms/{rq}/send/m.room.message/{txn}",
                      {"msgtype": "m.text", "body": message}, token=token)
    if code != 200:
        raise SystemExit(f"send failed: {code} {resp}")
    print(f"sent {message!r} as {me}")
    while time.time() < deadline:
        code, resp = call("GET", f"/_matrix/client/v3/rooms/{rq}/messages?dir=b&limit=50", token=token)
        for ev in resp.get("chunk", []) if code == 200 else []:
            if ev.get("type") == "m.room.message" and ev.get("sender") == bot:
                body = (ev.get("content") or {}).get("body", "")
                print(f"bot said: {body!r}")
                if expect in body:
                    print("DM ROUND-TRIP OK")
                    return 0
        time.sleep(2)
    print("timed out waiting for bot reply", file=sys.stderr)
    return 1


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["register"]:
        sys.exit(register(a[1], a[2]))
    if a[:1] == ["dm"]:
        sys.exit(dm(a[1], a[2], a[3], a[4], a[5], int(a[6]) if len(a) > 6 else 120))
    print(__doc__)
    sys.exit(2)
