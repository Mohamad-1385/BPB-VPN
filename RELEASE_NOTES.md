# ✨ Aether 1.4.0 — redesigned from the ground up

The app now ships as **Aether**: a new visual identity, a faster interface and five new ways
to connect.

## 🎨 New look

- **Aether branding** everywhere: new app name, header, launcher and notification icons.
- **Glass & aurora design:** frosted-glass cards over a soft aurora wash, coloured glows on the
  power button and the connected status, larger superellipse shapes and a new default *Aurora*
  theme colour (all six colour pickers still work, in light and dark).
- Refreshed setup wizard, home screen, status, connection, traffic and usage cards.

## 🚀 Five new connection types

Configure them from the home card (**Server → Set up**), or paste a share link — `ss://`,
`trojan://`, `hysteria2://`, `vless://…security=reality…`, `wireguard://` or a WireGuard config:

- **Shadowsocks** — TCP + UDP, 2022 and classic ciphers.
- **Trojan** — TLS with SNI, fingerprint and self-signed certificate support.
- **Hysteria 2** — QUIC, Salamander obfuscation and port hopping.
- **VLESS Reality** — vision flow, tcp / gRPC / WebSocket transports.
- **WireGuard** — your own endpoint, from a link or a config file.

All five carry UDP, support chain / Psiphon / Tor exits, and verify the tunnel before reporting
*connected*. Their credentials stay private to the device and are never included in exported
settings files.

## ⚡ Faster

- The once-a-second traffic sample no longer rebuilds the whole home page — the speed cards
  update on their own, so scrolling and animations stay smooth while connected.
- Static aurora background painted behind repaint boundaries: no per-frame work.

## 🔧 Build & reliability

- Tor, bridge and routing-data downloads now retry hard (the previous release build failed on a
  rate-limited Tor download).
- Release builds fall back to debug signing when the keystore secrets aren't configured, so an
  APK is always produced.

> TUIC is not included: the app's Xray-core build does not implement it. WireGuard covers the
> UDP/QUIC-era niche instead.

<table>
  <thead>
    <tr><th>OS</th><th>Download</th></tr>
  </thead>
  <tbody>
    <tr>
      <td rowspan="4">Android</td>
      <td><a href="https://github.com/Mohamad-1385/BPB-VPN/releases/download/v1.4.0/bpb-1.4.0-universal.apk"><img alt="APK Universal" src="https://img.shields.io/badge/APK-Universal-green?logo=android"></a></td>
    </tr>
    <tr>
      <td><a href="https://github.com/Mohamad-1385/BPB-VPN/releases/download/v1.4.0/bpb-1.4.0-arm64-v8a.apk"><img alt="APK ARM64" src="https://img.shields.io/badge/APK-arm64--v8a-green?logo=android"></a></td>
    </tr>
    <tr>
      <td><a href="https://github.com/Mohamad-1385/BPB-VPN/releases/download/v1.4.0/bpb-1.4.0-armeabi-v7a.apk"><img alt="APK ARMv7" src="https://img.shields.io/badge/APK-armeabi--v7a-green?logo=android"></a></td>
    </tr>
    <tr>
      <td><a href="https://github.com/Mohamad-1385/BPB-VPN/releases/download/v1.4.0/bpb-1.4.0-x86_64.apk"><img alt="APK x86_64" src="https://img.shields.io/badge/APK-x86__64-green?logo=android"></a></td>
    </tr>
  </tbody>
</table>
