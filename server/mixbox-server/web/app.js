// MIXbox Server panel - MIT licence - https://github.com/Appulavue/mixbox
"use strict";
const $ = (id) => document.getElementById(id);
let pollTimer = null;
let lastStatus = null;

async function api(path, opts = {}) {
  const o = { method: opts.method || "GET", credentials: "same-origin",
              headers: { "X-Requested-With": "mixbox" } };
  if (opts.body !== undefined) {
    o.headers["Content-Type"] = "application/json";
    o.body = JSON.stringify(opts.body);
  }
  const r = await fetch(path, o);
  let data = {};
  try { data = await r.json(); } catch (e) { /* empty */ }
  if (r.status === 401) { showLogin(); throw new Error("signed out"); }
  if (!r.ok) throw new Error(data.error || ("Error " + r.status));
  return data;
}

function showLogin() {
  clearInterval(pollTimer);
  $("dash").classList.add("hidden");
  $("login").classList.remove("hidden");
  $("loginHost").textContent = "Server panel · " + location.hostname;
  $("pw").focus();
}

function showDash() {
  $("login").classList.add("hidden");
  $("dash").classList.remove("hidden");
  refresh();
  clearInterval(pollTimer);
  pollTimer = setInterval(refresh, 2000);
}

function fmtDuration(sec) {
  if (sec == null || sec < 0) return "–";
  const h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60), s = Math.floor(sec % 60);
  return (h ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(s).padStart(2, "0");
}

function setPill(el, text, kind) {
  el.textContent = text;
  el.className = "pill" + (kind ? " " + kind : "");
}

const RELAY_TEXT = {
  "relaying": ["Relaying", "ok"], "waiting": ["Waiting for stream", ""],
  "reconnecting": ["Reconnecting", "warn"], "no-destination": ["No destination", "warn"],
  "idle": ["Idle", ""], "error": ["Error", "bad"],
};
const SERVICE_NAME = { youtube: "YouTube", facebook: "Facebook", custom: "Custom RTMP" };

async function refresh() {
  let s;
  try { s = await api("/api/status"); } catch (e) { return; }
  lastStatus = s;
  const inc = s.incoming, srv = s.server, rel = s.relay;

  $("topIp").textContent = srv.ip;
  if (inc.ready && rel.state === "relaying") setPill($("topState"), "Receiving and relaying", "ok");
  else if (inc.ready) setPill($("topState"), "Receiving", "ok");
  else setPill($("topState"), "Waiting for MIXbox", "");

  $("inBadge").textContent = inc.ready ? "● live from MIXbox" : "No stream";
  $("inBadge").className = "small " + (inc.ready ? "okc" : "muted");
  $("inRate").textContent = inc.ready ? (inc.bitrate_kbps / 1000).toFixed(1) + " Mb/s" : "–";
  $("inLinks").textContent = inc.ready && inc.links != null ? inc.links : "–";
  $("inFor").textContent = inc.ready && inc.since ? fmtDuration((Date.now() - Date.parse(inc.since)) / 1000) : "–";
  $("inSid").textContent = srv.stream_id;
  drawGraph(s.history);

  const rt = RELAY_TEXT[rel.state] || [rel.state, ""];
  const forTxt = rel.state === "relaying" && rel.since ? " · " + fmtDuration(Date.now() / 1000 - rel.since) : "";
  setPill($("relayPill"), rt[0] + forTxt, rt[1]);
  $("rService").textContent = rel.service ? SERVICE_NAME[rel.service] || rel.service : "Not set";
  $("rUrl").textContent = rel.url || "–";
  $("rKey").textContent = rel.key_masked || "–";
  $("rErr").textContent = rel.state === "reconnecting" && rel.last_error ? rel.last_error : "";

  renderProbe(s.probe, s.probe_time);

  if (document.activeElement !== $("sidInput")) $("sidInput").value = srv.stream_id;
  $("sIp").textContent = srv.ip;
  $("sPort").textContent = srv.port + " UDP";
  $("sCpu").textContent = (srv.cpu != null ? srv.cpu + "%" : "–") + " · " +
    (srv.mem_used_mb != null ? srv.mem_used_mb + " MB" : "–");
  $("sData").textContent = srv.data_month_gb != null ? srv.data_month_gb + " GB" : "–";
  $("sVer").textContent = srv.version + " · up " + (srv.uptime_s != null ? Math.floor(srv.uptime_s / 86400) + " days" : "–");
}

function renderProbe(p, t) {
  if (!p) return;
  $("probeTime").textContent = "Last probe: " + (t ? new Date(t * 1000).toLocaleTimeString() : "–");
  $("pCodec").textContent = p.video_codec + (p.video_profile ? " · " + p.video_profile : "");
  $("pRes").textContent = p.width && p.height ? p.width + " × " + p.height : "–";
  $("pFps").textContent = p.fps ? p.fps + " fps" : "–";
  $("pPix").textContent = p.pix_fmt || "–";
  $("pAudio").textContent = p.audio_codec ? p.audio_codec + (p.sample_rate ? " · " + (p.sample_rate / 1000) + " kHz" : "") +
    (p.channels === 2 ? " stereo" : p.channels === 1 ? " mono" : "") : "–";
  $("pAbr").textContent = p.audio_bitrate ? Math.round(p.audio_bitrate / 1000) + " kb/s" : "auto";
  $("pCompat").textContent = (p.compat_ok ? "✓ " : "⚠ ") + p.compat;
  $("pCompat").className = "small " + (p.compat_ok ? "okc" : "warn");
}

function drawGraph(hist) {
  const c = $("graph"), dpr = window.devicePixelRatio || 1;
  const W = c.clientWidth * dpr, H = 90 * dpr;
  c.width = W; c.height = H;
  const ctx = c.getContext("2d");
  ctx.clearRect(0, 0, W, H);
  const max = Math.max(2000, ...hist.map((h) => h[1])) * 1.15;
  ctx.strokeStyle = "#2a2e36"; ctx.lineWidth = 1;
  [1 / 3, 2 / 3].forEach((f) => { ctx.beginPath(); ctx.moveTo(0, H * f); ctx.lineTo(W, H * f); ctx.stroke(); });
  if (hist.length < 2) return;
  const now = Date.now() / 1000;
  ctx.strokeStyle = "#4ade80"; ctx.lineWidth = 2 * dpr; ctx.lineJoin = "round";
  ctx.beginPath();
  hist.forEach((h, i) => {
    const x = W * (1 - (now - h[0]) / 300), y = H - 4 * dpr - (H - 8 * dpr) * h[1] / max;
    if (i) ctx.lineTo(x, y); else ctx.moveTo(x, y);
  });
  ctx.stroke();
}

// ---- events -------------------------------------------------------------
$("loginForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  $("loginErr").textContent = "";
  try {
    await api("/api/login", { method: "POST", body: { password: $("pw").value } });
    $("pw").value = "";
    showDash();
  } catch (err) { $("loginErr").textContent = err.message; }
});

$("logout").addEventListener("click", async () => {
  try { await api("/api/logout", { method: "POST", body: {} }); } catch (e) { /* ignore */ }
  showLogin();
});

$("probeBtn").addEventListener("click", async () => {
  const b = $("probeBtn");
  b.disabled = true; b.textContent = "Probing…";
  try {
    const p = await api("/api/probe", { method: "POST", body: {} });
    renderProbe(p, Date.now() / 1000);
  } catch (err) {
    $("pCompat").textContent = err.message; $("pCompat").className = "small err";
  }
  b.disabled = false; b.textContent = "Probe input";
});

$("sidSave").addEventListener("click", async () => {
  const v = $("sidInput").value.trim();
  $("sidMsg").textContent = "";
  try {
    await api("/api/settings/stream-id", { method: "POST", body: { stream_id: v } });
    $("sidMsg").textContent = "Saved. Use '" + v + "' in MIXbox now.";
    $("sidMsg").className = "small okc";
  } catch (err) { $("sidMsg").textContent = err.message; $("sidMsg").className = "small err"; }
});

$("pwToggle").addEventListener("click", () => $("pwForm").classList.toggle("hidden"));

$("pwForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const msg = $("pwMsg");
  if ($("pwNew").value !== $("pwNew2").value) {
    msg.textContent = "The new passwords don't match."; msg.className = "small err"; return;
  }
  try {
    await api("/api/settings/password", { method: "POST", body: { current: $("pwCur").value, new: $("pwNew").value } });
    msg.textContent = "Password changed. Enter it in MIXbox on your laptop too."; msg.className = "small okc";
    ["pwCur", "pwNew", "pwNew2"].forEach((id) => { $(id).value = ""; });
  } catch (err) { msg.textContent = err.message; msg.className = "small err"; }
});

window.addEventListener("resize", () => { if (lastStatus) drawGraph(lastStatus.history); });

// start: signed in already?
api("/api/status").then(showDash).catch(() => showLogin());
