/// How traffic reaches the internet.
enum ConnectionMode {
  /// Aether's own route: VLESS over WebSocket + TLS through the worker (the product name is
  /// the display brand; the protocol badge still says what it is). See [ConnectionVariant].
  worker('Aether'),

  /// WireGuard to Cloudflare WARP (no worker); see [ConnectionVariant].
  warp('WARP'),

  /// Cloudflare WARP over MASQUE (CONNECT-IP over HTTP/2 or 3), with its own account; see
  /// [MasqueVariant].
  masque('MASQUE'),

  /// No worker: everything exits through Psiphon, which connects to its servers directly.
  psiphon('Psiphon'),

  /// No worker: everything (TCP) exits through Tor, which connects through built-in bridges.
  tor('Tor'),

  /// Direct packet mode: TLS fragmentation for TCP and UDP noise.
  serverless('Serverless'),

  /// SSH tunnel exposed to Xray as a local SOCKS5 proxy.
  ssh('SSH'),

  /// A direct Shadowsocks server (ShadowsocksSettings).
  shadowsocks('Shadowsocks'),

  /// A direct Trojan server over TLS (TrojanSettings).
  trojan('Trojan'),

  /// A direct Hysteria 2 server over QUIC (Hysteria2Settings).
  hysteria2('Hysteria 2'),

  /// A direct VLESS + REALITY server (RealitySettings).
  reality('VLESS Reality'),

  /// A direct WireGuard server (WireGuardSettings).
  wireguard('WireGuard'),

  /// A direct VLESS stream carried over Google Drive file storage (the XDRIVE transport).
  xdrive('XDRIVE'),

  /// A direct TUIC server over QUIC, run through the app's sing-box helper (TuicSettings).
  tuic('TUIC'),

  /// A direct AnyTLS server, run through the app's sing-box helper (AnytlSettings).
  anytls('AnyTLS'),

  /// A live-refreshed subscription of share links: every connect re-pings the servers
  /// and dials the fastest one (RealtimeSettings).
  realtime('Realtime Sub'),

  /// The same live subscription dialed as-is, but resolved through the local
  /// encrypted-DNS engine (core/dnsengine) instead of plain DNS (RealtimeSettings).
  dnsPath('DNS Path'),

  /// One-tap universal: the subscription at full speed (urltest pool with the local
  /// DoH engine), falling back to Psiphon when the subscription can't be reached —
  /// no configuration, it just connects (RealtimeSettings).
  auto('Aether Auto'),

  /// The subscription's fastest servers as a live urltest pool that switches on its
  /// own when one dies, resolved through the local DoH engine (RealtimeSettings).
  premium('Aether Premium'),

  /// The subscription connected instantly: no ping sweep on connect — the cached
  /// pick goes out while the ranking refreshes in the background (RealtimeSettings).
  instant('Aether Instant'),

  /// A pool of share links baked into the app: no URL, no fetch, press connect
  /// (builtinPool).
  free('Aether Free');

  final String label;
  const ConnectionMode(this.label);

  bool get isWarp => this == warp;

  /// A user-configured server dialed directly, without a worker (TUIC / AnyTLS dial through
  /// the app's local sing-box helper; the rest are Xray outbounds).
  bool get isDirectServer =>
      this == shadowsocks ||
      this == trojan ||
      this == hysteria2 ||
      this == reality ||
      this == wireguard ||
      this == xdrive ||
      this == tuic ||
      this == anytls ||
      this == realtime ||
      this == dnsPath ||
      this == auto ||
      this == premium ||
      this == instant ||
      this == free;

  /// Whether the tunnel carries UDP (so UDP traffic isn't refused and UDP chains can exit):
  /// the worker and SSH are TCP only, Tor too; Psiphon carries UDP over udpgw.
  bool get carriesUdp => switch (this) {
    warp ||
    masque ||
    shadowsocks ||
    trojan ||
    hysteria2 ||
    reality ||
    wireguard ||
    xdrive ||
    tuic ||
    realtime ||
    dnsPath ||
    auto ||
    premium ||
    instant ||
    free => true,
    worker || ssh || psiphon || tor || serverless || anytls => false,
  };

  /// Modes whose running connection is checked before it is reported as connected.
  bool get verifiesConnection =>
      this == worker ||
      this == warp ||
      this == masque ||
      this == ssh ||
      isDirectServer;

  /// Modes that connect through the deployed worker.
  bool get needsWorker => this == worker;

  /// Worker and WARP come in [ConnectionVariant]s.
  bool get hasVariants => this == worker || this == warp;
}

/// Worker: Normal, Fragment or Browser Dialer. WARP: Normal or Obfuscated.
enum ConnectionVariant {
  normal,
  fragment,
  obfuscated,
  browserDialer;

  /// The variants [mode] offers.
  static List<ConnectionVariant> of(ConnectionMode mode) =>
      mode == ConnectionMode.worker
      ? const [normal, fragment, browserDialer]
      : const [normal, obfuscated];

  String label(ConnectionMode mode) {
    if (mode == ConnectionMode.worker) {
      return switch (this) {
        normal => 'Normal',
        fragment => 'Fragment',
        browserDialer => 'Browser Dialer',
        obfuscated => 'Obfuscated',
      };
    }
    return switch (this) {
      normal => 'Normal',
      obfuscated => 'Obfuscated',
      fragment => 'Fragment',
      browserDialer => 'Browser Dialer',
    };
  }
}

/// MASQUE's home-page mode. Transport is chosen in MASQUE settings.
enum MasqueVariant {
  normal,
  obfuscated;

  String label(bool h3) => switch (this) {
    normal => 'Normal',
    obfuscated => h3 ? 'Obfuscated' : 'Fragment',
  };
}

/// Serverless configs: packet obfuscation (TLS fragmentation for TCP and UDP noise), or
/// MITM domain fronting (browsers only: it decrypts their TLS with the app's own CA,
/// see MitmCa).
enum ServerlessMode {
  dns('DNS'),
  packet('Packet'),
  domainFronting('Domain Fronting');

  final String label;
  const ServerlessMode(this.label);
}

class XrayBuild {
  final Map<String, dynamic> config;

  /// `routing` leaves probe dials to Xray so balancers and route rules still apply.
  final String probeOutboundTag;
  const XrayBuild(this.config, {this.probeOutboundTag = 'routing'});
}

typedef HostResolver = Future<List<String>> Function(
  String host, {
  required bool ipv6,
});
