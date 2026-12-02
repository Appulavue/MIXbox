# MIXbox Server

Receives the bonded stream from the MIXbox app and relays it to one destination
(YouTube, Facebook or a custom RTMP/RTMPS server) without re-encoding.

## Requirements

- A VPS with a public IPv4 address: **Ubuntu 24.04+** or **Debian 12+**, x86_64 or arm64
- 1 vCPU and 1 GB RAM is enough for one stream
- Root access over SSH
- A **fresh** server is recommended (the installer stops if ports 5000/udp or 443/tcp are taken)

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/Appulavue/mixbox/main/server/install.sh | sudo bash
```

The installer asks for:

| Question | Rules |
|---|---|
| Server password | 8–64 characters, no spaces, colons, quotes or backslashes. Used by the MIXbox app and the panel |
| Stream ID | 1–32 letters, numbers, `-` or `_` (e.g. `live`) |

**Without a terminal** (a provider's startup script), set both before running:

```bash
export MIXBOX_PASSWORD='your-password' MIXBOX_STREAM_ID='live'
curl -fsSL https://raw.githubusercontent.com/Appulavue/mixbox/main/server/install.sh | bash
```

## What gets installed

| Part | Role | Network |
|---|---|---|
| `srtla_rec` (BELABOX srtla) | Bonding receiver | **UDP 5000** (public) |
| MediaMTX | SRT server, stream API | localhost only |
| Relay (FFmpeg, stream copy) | Starts when the stream arrives, stops when it ends | outgoing RTMP/RTMPS |
| Panel + API | Status, probe, stream ID, password | **TCP 443** (HTTPS) |
| Certbot | Free Let's Encrypt certificate for the server's IP, renewed automatically | **TCP 80** (certificate checks) |

The firewall (ufw) allows only SSH, UDP 5000, TCP 443 and TCP 80.
If your provider has its own firewall (e.g. a Vultr firewall group), allow the same ports there.

## Commands

```
sudo mixbox-server status                 connection details and service state
sudo mixbox-server reset-password         set a new password
sudo mixbox-server set-stream-id NEW_ID   change the stream ID
sudo mixbox-server restart                restart all MIXbox services
mixbox-server logs [srtla|mediamtx|panel|relay]
sudo mixbox-server update                 update to the latest version (keeps settings)
sudo mixbox-server uninstall              remove MIXbox Server
```

## How the MIXbox app connects

- **Stream:** SRTLA to `<server IP>:5000`, SRT stream ID `publish:<stream ID>:mixbox:<password>`
  (the app builds this for you).
- **Destination and stream key:** sent by the app to the server's API over HTTPS
  (`POST /api/login`, then `POST /api/destination` with a Bearer token).
- **Panel:** `https://<server IP>`, signed in with the same password.

Install log: `/var/log/mixbox-install.log`
