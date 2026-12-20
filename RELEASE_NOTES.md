# ✨ Aether 1.8.1 — subscription connects that actually connect

A focused fix for Realtime Sub and DNS Path: both could pick a dead server
and sit on "Connecting" forever. The connect path is now decisive.

## 🔎 The ping decides before anything is dialed

- Every server is pinged before the tunnel starts (with a hard per-server
  deadline, so a stuck lookup drops that server instead of freezing the
  whole connect).
- **Servers that don't answer are dropped** from the pick, the ranking and
  Premium's pool. If nothing answers at all, one immediate re-sweep runs and
  then the connect fails with a clear message — a dead server is never
  handed to the tunnel.

## ⚕️ Dead picks heal themselves

- After connecting, if the tunnel hasn't come up within 20 seconds, the pick
  is declared dead, **blacklisted for this session** and the app reconnects
  onto the next ping-alive server — up to three tries, then a clean stop
  with "failed the connection check" instead of an endless Connecting.
- Realtime Sub, DNS Path, Instant and Free all ride this path (Premium and
  Auto keep their balancer + path guard).


## 📜 Earlier: Aether 1.8.0 — Auto & Premium, Location that lands

Four new press-connect connection types, a Location picker that finally takes
you where you click, and Psiphon that never hangs on a region without servers.

## 🚀 Four new types — just press Connect

- **Aether Auto** (the new default on a fresh install): connects through your
  subscription the moment you tap Connect — and if the subscription can't be
  reached at all, it falls back to Psiphon automatically. Always connects.
- **Aether Premium**: your subscription's **top-8 fastest servers** ride
  Xray's **least-ping balancer** — when one dies the next takes over on its
  own — with the encrypted-DNS engine and a new **path guard** watching every
  server's health (a dead pool triggers an automatic reconnect).
- **Aether Instant**: no ping sweep on connect — the cached pick goes out
  immediately while the ranking refreshes in the background.
- **Aether Free**: a pool of share links baked into the app — no URL, no
  fetch, no account.

All four need zero configuration: pick the type, press Connect.

## 📍 Location actually lands where you pick

- The app now ships a bundled GeoIP table (49 menu countries): every server in
  the pool is matched to its country, and **subscription types ping only the
  servers in the country you chose** — pick Germany and the connection (and
  the My-IP check) really is in Germany.
- The Location menu shows **only countries your subscription actually has**.
- Free / Instant picks the fastest server inside the chosen country too.

## 🌍 Psiphon: every region connects

- The Psiphon Location menu is built from Psiphon's **live server list** (the
  same list the core downloads), so it only offers regions that exist — with
  a known-good fallback set when offline.
- If the chosen region has no server available, Psiphon **falls back to the
  fastest one after 12 seconds** instead of hanging forever.

## 🧪 Under the hood

- New `core/pathguard` Go engine: TCP health-probes the pool on
  `127.0.0.1:1055` and serves its state; a supervisor in the app polls it
  while connected and reconnects when the whole pool stops answering.
- CI now compiles and tests the path guard alongside the DNS engine on every
  push.


## 📜 Earlier: Aether 1.7.0 — Realtime Sub & DNS Path

Two subscription-powered connection types: the app now keeps a live server list,
picks the fastest one on every connect, and a brand-new local engine carries your
DNS over an encrypted path.

## ⚡ Realtime Sub — live subscription, fastest server every time

- One **subscription URL** (ships with the whitedns base64 list: 506 servers —
  VLESS-Reality, VMess, Shadowsocks, Hysteria 2) feeds a new connection type.
- On every connect the list is refreshed when it is older than **Refresh (seconds)**
  (default 30; a failed fetch falls back to the cached servers), then every server
  is **pinged live over TCP in parallel** and the fastest one is dialed — built for
  sub-100 ms handshakes with no manual switching.
- The home card shows the picked server (`host:port`) and the **SUB** badge;
  Settings shows the live server count.

## 🛡️ DNS Path — new method, new core, new engine

- **DNS Path** rides the same live subscription for the connection and resolves
  through a **brand-new Go engine** (`core/dnsengine`): a local DNS listener that
  forwards every query over **encrypted DNS (DoH)** to Cloudflare / Google with
  failover — the resolution path can't be poisoned or hijacked on the wire.
- Xray hands its queries to the engine first; geo-local rules keep their own
  servers, so local domains stay fast.
- The engine starts and stops with the connection, compiled into the app core
  alongside Xray and sing-box.

## 🧪 Under the hood

- A new CI job compiles the Go cores and runs their tests on every push, so a
  core mistake surfaces before a release.
- The chain-proxy builder was unified: the subscription dial and chain exits now
  share one outbound builder.


## 📜 Earlier: Aether 1.6.0 — new engines, new look

Two new connection types ride a brand-new **sing-box** engine, WARP's handshake is
fixed for everyone, Location now works on every type, and the whole app got a
graphical pass — a new shield logo, deeper glass and polished menus.

## 🆕 TUIC and AnyTLS — two new connection types

- **TUIC** (QUIC, UDP-capable, UUID + password, congestion control and UDP relay
  mode) and **AnyTLS** (TLS with pooling, password auth) join the type list with
  full settings forms, badges and home shortcuts.
- They run on a new **sing-box** helper inside the app's core: sing-box dials the
  server from a local SOCKS inbound and Xray keeps doing what it always did — TUN,
  routing, DNS, per-app VPN, chain proxies and exits all work unchanged.
- Like every other direct type, their credentials are private device data: they
  never appear in exported files.

## 🔧 WARP connects again

WARP now sends the account's **reserved bytes** (from its `client_id`) in the
handshake — the classic "connects forever" failure was Cloudflare rejecting zero
reserved bytes. Existing registrations pick the fix up automatically.

## 📍 Location on every type

The **Location** row is settable on all connection types and never switches your
type: the country is a stored preference, region-capable exits (Psiphon) honour it
when they run, and the row always shows your choice. Psiphon's country list grew
to its full built-in set — **49 countries**.

## 🎨 Graphical redesign

- A new professional **Aether shield** — aurora ribbons in glass — as the launcher
  icon on every density and in the app header and setup wizard.
- **Glass with real depth**: a lit-from-top wash on every card, gradient accent
  bars on all section headers, and menus whose trigger chip and selected row carry
  the Aether gradient.
- Setup wizard welcome shows the new mark.

## 📦 Also in this release

- The connection type list, badges and server shortcuts know TUIC and AnyTLS.
- Settings → Server connections lists both new types with their own tiles.
