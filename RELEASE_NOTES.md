# ✨ Aether 1.5.0 — the super update

Every core and engine is current, the VLESS connection gained a pre-connect **Location**
picker, one tap picks the **Fastest** path, and a brand-new transport — **XDRIVE**, VLESS
over Google Drive — joins the connection types.

## 🧠 Cores at their latest commits

- **Xray-core** updated to the December 16 build (past the v26.11.9 release): the new
  VLESS multiplex key names, XDRIVE transport and the latest protocol fixes.
- **Psiphon** exit updated to the December 16 build.
- Tor (lyrebird) and the Geo data (geoip / geosite) keep auto-discovering the newest
  versions at build time; the Cloudflare worker is already at the latest upstream.
- The build scripts now resolve their pinned commit with `go get` before compiling, so
  the pins can never drift from the real revision.

## 📍 Location before you connect

The connection card now has a **Location** row on every type. Pick a country and the
type switches to the region-capable exit (Psiphon) pinned to that country; *Fastest*
leaves the exit free. It replaces the old Region row and works for VLESS, Aether,
direct servers and the rest.

## ⚡ Fastest — one tap, best path

A **Fastest** button on the connection card measures every type you use (each ping is
remembered), then switches to the best-measured one with no pinned exit or region and
connects — or re-routes the running session to it. Connections now also measure their
ping automatically the moment they come up.

## 🚀 Faster dialing

- VLESS uses **TCP Fast Open** by default and re-tests its speed every **30 s**
  instead of 60 s.
- Pings, speed intervals and the connection verification path were tightened across
  the board (Cloudflare `generate_204` probes, three-sample balancers).

## 📦 XDRIVE — VLESS over Google Drive

A new direct type: your VLESS stream is carried through a Google Drive folder both
ends share — no public IP needed on the server. Configure it from the home card
(**Server → Set up**):

- a real Google front address the transport dials on 443,
- the VLESS UUID and the **encryption** half of an `xray vlessenc` pair
  (the server holds the matching `decryption`),
- the Drive folder id and a Google Cloud OAuth client id / secret / refresh token,
- carrier **h2** (TCP) or **h3** (QUIC) under a Google SNI (default `www.google.com`).

XDRIVE uses VLESS multiplexing at 128 streams, carries UDP, verifies the tunnel like
the other direct types, and its credentials never leave the device (exports strip
them, like every other server type).
