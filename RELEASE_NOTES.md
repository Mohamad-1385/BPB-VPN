# ✨ Aether 1.6.0 — new engines, new look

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
