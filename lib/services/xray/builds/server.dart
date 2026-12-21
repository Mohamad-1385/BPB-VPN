import 'dart:io';

import '../context.dart';
import '../models.dart';
import '../outbounds.dart' as outbound;
import '../stream.dart';
import '../util.dart';
import 'assemble.dart';
import 'chain.dart';

/// The direct server types: one outbound to the user's own server (the chain proxy, when it is
/// the exit, dialed first like every other type). Each type reads its section of the profile;
/// the connection type's settings page (from the home card) writes them.
Future<XrayBuild> buildServerConnection(XrayContext ctx) {
  if (!_configured(ctx)) throw StateError(_configureHint(ctx.mode));
  final server = _serverAddress(ctx)!;
  return assemble(
    ctx,
    outbounds: [...chainOutbounds(ctx), _serverOutbound(ctx, server)],
    isBalancer: false,
    outboundAddrs: [server],
  );
}

bool _configured(XrayContext ctx) => switch (ctx.mode) {
  ConnectionMode.shadowsocks => ctx.profile.shadowsocks.isConfigured,
  ConnectionMode.trojan => ctx.profile.trojan.isConfigured,
  ConnectionMode.hysteria2 => ctx.profile.hysteria2.isConfigured,
  ConnectionMode.reality => ctx.profile.reality.isConfigured,
  ConnectionMode.wireguard => ctx.profile.wireguard.isConfigured,
  ConnectionMode.xdrive => ctx.profile.xdrive.isConfigured,
  _ => false,
};

/// The type's `server` field, trimmed; null when empty.
String? _serverAddress(XrayContext ctx) => switch (ctx.mode) {
  ConnectionMode.shadowsocks => ctx.profile.shadowsocks.server.trim(),
  ConnectionMode.trojan => ctx.profile.trojan.server.trim(),
  ConnectionMode.hysteria2 => ctx.profile.hysteria2.server.trim(),
  ConnectionMode.reality => ctx.profile.reality.server.trim(),
  ConnectionMode.wireguard => ctx.profile.wireguard.server.trim(),
  ConnectionMode.xdrive => ctx.profile.xdrive.server.trim(),
  _ => '',
}.emptyToNull;

extension on String {
  String? get emptyToNull => trim().isEmpty ? null : this;
}

String _configureHint(ConnectionMode mode) => switch (mode) {
  ConnectionMode.shadowsocks =>
    'Configure a Shadowsocks server first from the home card.',
  ConnectionMode.trojan => 'Configure a Trojan server first from the home card.',
  ConnectionMode.hysteria2 =>
    'Configure a Hysteria 2 server first from the home card.',
  ConnectionMode.reality =>
    'Configure a VLESS Reality server first from the home card.',
  ConnectionMode.wireguard =>
    'Configure a WireGuard server first from the home card.',
  ConnectionMode.xdrive =>
    'Configure an XDRIVE server first from the home card.',
  _ => 'Configure the server first from the home card.',
};

outbound.Outbound _serverOutbound(XrayContext ctx, String server) =>
    switch (ctx.mode) {
      ConnectionMode.shadowsocks => _shadowsocks(ctx, server),
      ConnectionMode.trojan => _trojan(ctx, server),
      ConnectionMode.hysteria2 => _hysteria2(ctx, server),
      ConnectionMode.reality => _reality(ctx, server),
      ConnectionMode.wireguard => _wireguard(ctx, server),
      ConnectionMode.xdrive => _xdrive(ctx, server),
      _ => throw StateError('Not a direct server type: ${ctx.mode.name}'),
    };

/// XDRIVE: VLESS with its required encryption and a 128-way multiplex, carried over the Drive
/// folder. The transport dials the Google front with h2 (TCP) or h3 (QUIC) under a Google SNI.
outbound.Vless _xdrive(XrayContext ctx, String s) {
  final cfg = ctx.profile.xdrive;
  return outbound.Vless(
    tag: 'proxy',
    address: s,
    port: cfg.port,
    id: cfg.uuid,
    encryption: cfg.encryption,
    multiplex: const outbound.Multiplex(concurrency: 128, xudpConcurrency: 128),
    streamSettings: StreamSettings(
      network: Xdrive(
        remoteFolder: cfg.folder.trim(),
        service: 'google-drive',
        secrets: [
          cfg.clientId.trim(),
          cfg.clientSecret.trim(),
          cfg.refreshToken.trim(),
        ],
      ),
      security: Tls(
        serverName: cfg.sni.trim().isEmpty ? 'www.google.com' : cfg.sni.trim(),
        fingerprint: 'chrome',
        alpn: cfg.network == 'h3' ? const ['h3'] : const ['h2'],
      ),
      sockopt: _dial(ctx, s),
    ),
  );
}

/// Socket options for dialing the server: a domain needs the local DNS (UseIP) and prefers the
/// faster address family; an IP is dialed as it is. Every dial asks for TCP Fast Open (the
/// app's default switch, [VlessSettings.enableTcpFastOpen]): the handshake data rides the
/// SYN, so each connection starts one RTT earlier.
Sockopt? _dial(XrayContext ctx, String server, {bool udp = false}) {
  if (udp) {
    return isDomain(server) ? const Sockopt(domainStrategy: 'UseIP') : null;
  }
  if (!isDomain(server)) {
    return Sockopt(tcpFastOpen: ctx.vless.enableTcpFastOpen);
  }
  return Sockopt(
    domainStrategy: 'UseIP',
    tcpFastOpen: ctx.vless.enableTcpFastOpen,
    happyEyeballs: HappyEyeballs(prioritizeIPv6: ctx.general.preferIpv6),
  );
}

outbound.Shadowsocks _shadowsocks(XrayContext ctx, String s) {
  final cfg = ctx.profile.shadowsocks;
  return outbound.Shadowsocks(
    tag: 'proxy',
    address: s,
    port: cfg.port,
    method: cfg.method,
    password: cfg.password,
    streamSettings: StreamSettings(sockopt: _dial(ctx, s)),
  );
}

outbound.Trojan _trojan(XrayContext ctx, String s) {
  final cfg = ctx.profile.trojan;
  return outbound.Trojan(
    tag: 'proxy',
    address: s,
    port: cfg.port,
    password: cfg.password,
    streamSettings: StreamSettings(
      security: Tls(
        serverName: cfg.sni.trim().isEmpty ? s : cfg.sni.trim(),
        fingerprint: cfg.tlsFingerprint,
        allowInsecure: cfg.allowInsecure ? true : null,
      ),
      sockopt: _dial(ctx, s),
    ),
  );
}

outbound.Vless _reality(XrayContext ctx, String s) {
  final cfg = ctx.profile.reality;
  final transport = cfg.transport;
  final path = cfg.path.trim();
  return outbound.Vless(
    tag: 'proxy',
    address: s,
    port: cfg.port,
    id: cfg.uuid,
    flow: cfg.flow.isEmpty ? null : cfg.flow,
    streamSettings: StreamSettings(
      network: switch (transport) {
        'grpc' => Grpc(
          authority: cfg.authority.isEmpty ? null : cfg.authority,
          serviceName: path.isEmpty ? null : path,
        ),
        'ws' => Ws(
          host: cfg.host.isEmpty ? null : cfg.host,
          path: path.isEmpty ? '/' : path,
        ),
        _ => null,
      },
      security: Reality(
        serverName: cfg.sni,
        fingerprint: cfg.fingerprint,
        publicKey: cfg.publicKey,
        shortId: cfg.shortId.isEmpty ? null : cfg.shortId,
        spiderX: cfg.spiderX.isEmpty ? '/' : cfg.spiderX,
      ),
      sockopt: _dial(ctx, s),
    ),
  );
}

/// Hysteria 2 over QUIC: auth lives in the hysteria network, SNI in TLS, Salamander obfuscation
/// and port hopping as UDP masks (the chain proxy builds them the same way).
outbound.Hysteria _hysteria2(XrayContext ctx, String s) {
  final cfg = ctx.profile.hysteria2;
  final masks = <UdpMask>[
    if (cfg.obfsPassword.isNotEmpty) Salamander(cfg.obfsPassword),
    if (cfg.portHopping.isNotEmpty) UdpHop(cfg.portHopping),
  ];
  return outbound.Hysteria(
    tag: 'proxy',
    address: s,
    port: cfg.port,
    streamSettings: StreamSettings(
      network: Hysteria(auth: cfg.auth.isEmpty ? null : cfg.auth),
      security: Tls(
        serverName: cfg.sni.trim().isEmpty ? s : cfg.sni.trim(),
        allowInsecure: cfg.allowInsecure ? true : null,
      ),
      sockopt: _dial(ctx, s, udp: true),
      finalmask: masks.isEmpty ? null : FinalMask(udp: masks),
    ),
  );
}

outbound.WireGuard _wireguard(XrayContext ctx, String s) {
  final cfg = ctx.profile.wireguard;
  final reserved = cfg.reserved;
  return outbound.WireGuard(
    tag: 'proxy',
    secretKey: cfg.privateKey,
    address: cfg.address,
    peers: [
      outbound.Peer(
        endpoint:
            '${s.contains(':') ? '[$s]' : s}:${cfg.port}',
        publicKey: cfg.publicKey,
        preSharedKey: cfg.presharedKey.isEmpty ? null : cfg.presharedKey,
        keepAlive: cfg.keepAlive <= 0 ? null : cfg.keepAlive,
        allowedIPs: cfg.allowedIps,
      ),
    ],
    mtu: cfg.mtu <= 0 ? null : cfg.mtu,
    reserved: reserved.length == 3 ? reserved : null,
    // Only the config's own IPs: names resolve inside the tunnel anyway.
    remoteDNS: cfg.dns
        .where((d) => InternetAddress.tryParse(d) != null)
        .toList(),
    streamSettings: StreamSettings(sockopt: _dial(ctx, s, udp: true)),
  );
}
