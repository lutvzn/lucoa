"""Hermes dashboard sign-in checks, run inside the container by tests/smoke.sh.

Reads the generated password from the private file dashboard-auth.sh wrote and
never prints it. Checks that anonymous and wrong-password requests are refused,
that the right password signs in, and that the password, its hash and the signing
secret appear in no response body.
"""

import http.cookiejar
import json
import os
import pathlib
import sys
import urllib.error
import urllib.request

BASE = "http://127.0.0.1:8787"
state = pathlib.Path(os.environ["XDG_STATE_HOME"]) / "lucoa"
password_file = state / "dashboard-password"
password = password_file.read_text().strip()
assert len(password) >= 24, "generated password is too short"
assert password_file.stat().st_mode & 0o077 == 0, "password file is readable by others"
seen = []


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def request(opener, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data)
    if data is not None:
        req.add_header("content-type", "application/json")
    try:
        with opener.open(req, timeout=10) as res:
            status, headers, text = res.status, res.headers, res.read().decode(errors="replace")
    except urllib.error.HTTPError as err:
        status, headers, text = err.code, err.headers, err.read().decode(errors="replace")
    seen.append(text)
    return status, headers, text


def fail(message):
    print(f"FAIL: dashboard: {message}", file=sys.stderr)
    sys.exit(1)


anon = urllib.request.build_opener(NoRedirect)
status, headers, _ = request(anon, "/")
if status != 302 or "/login" not in headers.get("location", ""):
    fail(f"anonymous / gave {status}, not a redirect to /login")
for path in ("/api/config", "/api/sessions", "/api/env"):
    status, _, _ = request(anon, path)
    if status != 401:
        fail(f"anonymous {path} gave {status}, not 401")

status, _, _ = request(anon, "/auth/password-login",
                       {"provider": "basic", "username": "lutvzn", "password": password + "x"})
if status != 401:
    fail(f"wrong password gave {status}, not 401")
status, _, _ = request(anon, "/auth/password-login",
                       {"provider": "basic", "username": "someone", "password": password})
if status != 401:
    fail(f"wrong username gave {status}, not 401")

jar = http.cookiejar.CookieJar()
user = urllib.request.build_opener(NoRedirect, urllib.request.HTTPCookieProcessor(jar))
status, _, _ = request(user, "/auth/password-login",
                       {"provider": "basic", "username": "lutvzn", "password": password})
if status != 200:
    fail(f"right password gave {status}, not 200")
status, _, _ = request(user, "/api/config")
if status != 200:
    fail(f"signed-in /api/config gave {status}, not 200")

# lucoa keeps the hash and signing secret in its own file, not config.yaml.
auth_env = (state / "dashboard-auth.env").read_text()
secrets = [password] + [line.split("=", 1)[1].strip("'")
                        for line in auth_env.splitlines()
                        if line.startswith(("HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH=",
                                            "HERMES_DASHBOARD_BASIC_AUTH_SECRET="))]
if len(secrets) != 3:
    fail("dashboard-auth.env lacks the hash or the signing secret")
for body in seen:
    if any(secret and secret in body for secret in secrets):
        fail("a response exposed the password, its hash or the signing secret")
print("PASS: dashboard refuses anonymous, wrong-password and wrong-user requests; the password signs in")
