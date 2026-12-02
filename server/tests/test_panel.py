#!/usr/bin/env python3
"""Local test of the MIXbox Server panel/API against a mock MediaMTX API."""
import json, os, subprocess, sys, tempfile, threading, time, urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
PANEL = os.path.join(HERE, "..", "mixbox-server", "panel.py")
RELAY = os.path.join(HERE, "..", "mixbox-server", "relay.sh")
tmp = tempfile.mkdtemp()
CONF, STATE = os.path.join(tmp, "etc"), os.path.join(tmp, "state")
os.makedirs(STATE)
ENV = dict(os.environ, MIXBOX_CONFIG_DIR=CONF, MIXBOX_STATE_DIR=STATE,
           MIXBOX_MTX_API="http://127.0.0.1:19997", MIXBOX_RTSP_BASE="rtsp://127.0.0.1:1")
results = []
def check(name, cond, extra=""):
    results.append(bool(cond)); print(("PASS " if cond else "FAIL ") + name + (f"  [{extra}]" if extra and not cond else ""))

# ---- mock MediaMTX API ----
MTX = {"ready": True, "bytes": 0}
class M(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        MTX["bytes"] += 1_500_000 // 2 * 2   # ~6 Mb/s at 2 s sampling
        body = json.dumps({"name": "live", "ready": MTX["ready"], "readyTime": "2026-12-02T08:00:00Z",
                           "tracks": ["H264", "MPEG-4 Audio"], "bytesReceived": MTX["bytes"],
                           "source": {"type": "srtConn"}}).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(body)
threading.Thread(target=ThreadingHTTPServer(("127.0.0.1", 19997), M).serve_forever, daemon=True).start()

# ---- init ----
r = subprocess.run([sys.executable, PANEL, "init", "--stream-id", "live", "--public-ip", "203.0.113.7"],
                   env=dict(ENV, MIXBOX_PASSWORD="good-pass-123"), capture_output=True, text=True)
check("init writes config", r.returncode == 0 and os.path.exists(os.path.join(CONF, "config.json")), r.stderr)
cfg = json.load(open(os.path.join(CONF, "config.json")))
check("password stored hashed, not plain", "good-pass-123" not in json.dumps(cfg) and cfg["pw_hash"].startswith("pbkdf2$"))
yml = open(os.path.join(CONF, "mediamtx.yml")).read()
check("mediamtx: publish needs user+hashed pass on path 'live'", "user: mixbox" in yml and cfg["mtx_sha"] in yml and "path: live" in yml)
check("mediamtx: SRT/RTSP/API only on localhost", "srtAddress: 127.0.0.1:8890" in yml and "rtspAddress: 127.0.0.1:8554" in yml and "apiAddress: 127.0.0.1:9997" in yml)
check("mediamtx: relay runs on ready", "runOnReady:" in yml and "relay.sh $MTX_PATH" in yml)
check("config files private (0600)", oct(os.stat(os.path.join(CONF, "config.json")).st_mode)[-3:] == "600")
bad = subprocess.run([sys.executable, PANEL, "init", "--stream-id", "bad id!"], env=dict(ENV, MIXBOX_PASSWORD="good-pass-123"), capture_output=True, text=True)
check("invalid stream ID rejected", bad.returncode != 0)
bad = subprocess.run([sys.executable, PANEL, "set-password"], env=dict(ENV, MIXBOX_PASSWORD="a:b c"), capture_output=True, text=True)
check("password with colon/space rejected", bad.returncode != 0)

# ---- serve ----
srv = subprocess.Popen([sys.executable, PANEL, "serve", "--http", "--port", "18443", "--bind", "127.0.0.1"], env=ENV,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
time.sleep(1.2)
B = "http://127.0.0.1:18443"
def req(path, method="GET", body=None, token=None, cookie=None, xrw=True):
    h = {}
    if body is not None: h["Content-Type"] = "application/json"
    if token: h["Authorization"] = "Bearer " + token
    if cookie: h["Cookie"] = "mixbox_session=" + cookie
    if xrw: h["X-Requested-With"] = "mixbox"
    rq = urllib.request.Request(B + path, method=method, headers=h, data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(rq, timeout=25) as r: return r.status, json.loads(r.read() or b"{}"), dict(r.headers)
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}"), dict(e.headers)

c, d, _ = req("/api/hello"); check("hello works without login", c == 200 and d.get("app") == "mixbox-server")
c, d, _ = req("/api/status"); check("status needs login (401)", c == 401)
c, d, _ = req("/api/login", "POST", {"password": "wrong-pass"}); check("wrong password -> 403", c == 403)
c, d, hdr = req("/api/login", "POST", {"password": "good-pass-123"})
tok = d.get("token"); check("login returns token + secure-ish cookie", c == 200 and tok and "HttpOnly" in hdr.get("Set-Cookie", "") and "SameSite=Strict" in hdr.get("Set-Cookie", ""))
time.sleep(4.5)
c, s, _ = req("/api/status", token=tok)
check("status: incoming ready with bitrate", c == 200 and s["incoming"]["ready"] and s["incoming"]["bitrate_kbps"] > 1000, s.get("incoming"))
check("status: server details", s["server"]["ip"] == "203.0.113.7" and s["server"]["port"] == 5000 and s["server"]["stream_id"] == "live")
check("status: relay waits for a destination", s["relay"]["state"] == "no-destination")
check("status: history for the graph", len(s["history"]) >= 2)

c, d, _ = req("/api/destination", "POST", {"service": "youtube", "url": "", "key": "abcd-efgh-ijkl-mnop"}, token=tok)
check("destination saved (YouTube default URL)", c == 200 and d["destination"]["url"].startswith("rtmp://a.rtmp.youtube.com"))
check("key returned masked", d["destination"]["key_masked"].endswith("mnop") and "abcd" not in d["destination"]["key_masked"])
c, d, _ = req("/api/destination", "POST", {"service": "custom", "url": "http://evil", "key": "k"}, token=tok)
check("non-RTMP URL rejected", c == 400)
c, d, _ = req("/api/destination", "POST", {"service": "custom", "url": "rtmp://x/app", "key": "k'; rm -rf /"}, token=tok)
check("key with quotes/spaces rejected", c == 400)
dest = json.load(open(os.path.join(CONF, "destination.json")))
check("destination file private and holds real key", dest["key"] == "abcd-efgh-ijkl-mnop" and oct(os.stat(os.path.join(CONF, "destination.json")).st_mode)[-3:] == "600")

c, d, _ = req("/api/destination", "POST", {"service": "facebook", "key": "zzzz-1234"}, cookie=tok, xrw=False)
check("cookie POST without X-Requested-With blocked (CSRF)", c == 403)
c, d, _ = req("/api/destination", "POST", {"service": "facebook", "key": "zzzz-1234"}, cookie=tok, xrw=True)
check("cookie POST from panel page allowed", c == 200 and d["destination"]["url"].startswith("rtmps://"))

c, d, _ = req("/api/settings/stream-id", "POST", {"stream_id": "church"}, token=tok)
check("stream ID can't change while live (409)", c == 409)
MTX["ready"] = False; time.sleep(2.5)
c, d, _ = req("/api/settings/stream-id", "POST", {"stream_id": "church"}, token=tok)
yml = open(os.path.join(CONF, "mediamtx.yml")).read()
check("stream ID changed when idle, MediaMTX config updated", c == 200 and "path: church" in yml and "\n  church:\n" in yml)
c, d, _ = req("/api/probe", "POST", {}, token=tok)
check("probe refuses when no stream", c == 409)

c, d, _ = req("/api/settings/password", "POST", {"current": "nope", "new": "another-pass-1"}, token=tok)
check("password change needs current password", c == 403)
c, d, _ = req("/api/settings/password", "POST", {"current": "good-pass-123", "new": "another-pass-1"}, token=tok)
c2, d2, _ = req("/api/login", "POST", {"password": "another-pass-1"})
check("password changed, new password works", c == 200 and c2 == 200)

for i in range(10): req("/api/login", "POST", {"password": "bad"})
c, d, _ = req("/api/login", "POST", {"password": "another-pass-1"})
check("10 wrong passwords -> locked out 15 min (429)", c == 429)

with urllib.request.urlopen(B + "/") as r:
    html = r.read().decode(); csp = r.headers.get("Content-Security-Policy", "")
check("panel page served with strict CSP", "MIXbox Server" in html and "script-src 'self'" in csp and "frame-ancestors 'none'" in csp)
with urllib.request.urlopen(B + "/logo.png") as r:
    check("logo served", r.headers.get("Content-Type") == "image/png" and len(r.read()) > 1000)
srv.terminate()

# ---- relay.sh ----
fake = os.path.join(tmp, "bin"); os.makedirs(fake)
open(os.path.join(fake, "ffmpeg"), "w").write('#!/bin/bash\nprintf "%s\\n" "$@" > "$MIXBOX_STATE_DIR/ffmpeg.args"\n')
os.chmod(os.path.join(fake, "ffmpeg"), 0o755)
renv = dict(ENV, PATH=fake + ":" + os.environ["PATH"])
json.dump({"service": "custom", "url": "rtmp://live.example.com/app/", "key": "k3y&with$pecial", "updated": 1}, open(os.path.join(CONF, "destination.json"), "w"))
r = subprocess.run(["bash", RELAY, "church"], env=renv, capture_output=True, text=True, timeout=10)
args = open(os.path.join(STATE, "ffmpeg.args")).read().split("\n")
check("relay: reads local RTSP of the stream", "rtsp://127.0.0.1:8554/church" in args)
check("relay: stream copy to URL/key, special chars intact", "-c" in args and "copy" in args and "rtmp://live.example.com/app/k3y&with$pecial" in args)
st = json.load(open(os.path.join(STATE, "relay.json")))
check("relay: status file says relaying", st["state"] == "relaying" and st["pid"] > 0)
os.remove(os.path.join(CONF, "destination.json"))
p = subprocess.Popen(["bash", RELAY, "church"], env=renv); time.sleep(1); p.kill()
st = json.load(open(os.path.join(STATE, "relay.json")))
check("relay: no destination -> waits, says so", st["state"] == "no-destination")

print("\nALL PASSED" if all(results) else f"\n{results.count(False)} FAILED")
sys.exit(0 if all(results) else 1)
