<p align="center"><img src="server/mixbox-server/web/logo.png" alt="MIXbox" height="90"></p>

<h3 align="center">Free, open-source bonded streaming for OBS</h3>

<p align="center">
MIXbox combines several 4G/5G dongles, phones and Wi-Fi into one reliable live stream (SRTLA),
with BELABOX-style adaptive bitrate, a live dock inside OBS, and your own <b>MIXbox Server</b>
that relays to YouTube, Facebook or any RTMP service.<br>By <b>AppulaVue</b>.
</p>

---

## How it works

```
Camera → OBS (encode once) → MIXbox app ═ 4G/5G/Wi-Fi links ═▶ MIXbox Server (your VPS) → YouTube / Facebook / RTMP
                ▲                                                        │
                └──────────── adaptive bitrate feedback ◀────────────────┘
```

- **MIXbox app** (Windows, with OBS): finds your internet links automatically, bonds them, adapts the
  OBS encoder bitrate to the network, and gives you a dock with GO LIVE, target bitrate and link status.
- **MIXbox Server** (any small VPS): receives the bonded stream and relays it, with no re-encoding.

## 1. Install MIXbox Server

Create a VPS with any provider (Ubuntu 24.04, 1 vCPU, 1 GB RAM is enough), SSH in, and run:

```bash
curl -fsSL https://raw.githubusercontent.com/Appulavue/mixbox/main/server/install.sh | sudo bash
```

It asks for a **password** and a **stream ID**, installs everything (about 3–5 minutes), and shows:

```
Server IP     203.0.113.7
Port          5000  (SRTLA, UDP)
Stream ID     live
Server panel  https://203.0.113.7
```

Enter these and your password in the MIXbox app. Details: [server/README.md](server/README.md).

## 2. Install the MIXbox app

*Coming soon.*

## Support MIXbox

MIXbox is free. If it helps your streams, you can support its development:
**[Sponsor MIXbox on GitHub](https://github.com/sponsors/Appulavue)**.

Need help setting it up, or want it set up for you? Contact AppulaVue.

## Licence and credits

- MIXbox code: **MIT licence** (see [LICENSE](LICENSE)).
- The **MIXbox name and the AppulaVue / MIXbox logos** are not covered by the code licence.
  Forks and modified versions must use their own name and logo.
- MIXbox Server downloads and runs these separate open-source projects, each under its own licence:
  [BELABOX srtla](https://github.com/BELABOX/srtla) (bonding receiver),
  [MediaMTX](https://github.com/bluenviron/mediamtx) (SRT server),
  [FFmpeg](https://ffmpeg.org) (relay and probe),
  [Certbot / Let's Encrypt](https://certbot.eff.org) (HTTPS certificate).
