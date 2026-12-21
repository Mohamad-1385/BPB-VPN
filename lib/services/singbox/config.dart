import '../../models/settings.dart';
import '../xray/builds/constants.dart';
import '../xray/models.dart';

/// The sing-box config for the TUIC / AnyTLS types: a local SOCKS inbound on
/// [singboxPort] that Xray dials as its proxy outbound, and the server outbound on the
/// other side. The Go side (core/singbox) starts it next to Xray, like the SSH SOCKS.
Map<String, dynamic> singboxConfigFor(ConnectionMode mode, Profile profile) =>
    switch (mode) {
      ConnectionMode.tuic => _tuic(profile.tuic),
      ConnectionMode.anytls => _anytls(profile.anytls),
      _ => throw StateError('Not a sing-box type: ${mode.name}'),
    };

Map<String, dynamic> _base({
  required Map<String, dynamic> outbound,
  required bool udp,
}) => {
  'log': {'level': 'warn'},
  'dns': {
    // The system resolver: sing-box only needs it when the server is a hostname.
    'servers': [
      {'type': 'local', 'tag': 'local'},
    ],
  },
  'inbounds': [
    {
      'type': 'socks',
      'tag': 'singbox-in',
      'listen': '127.0.0.1',
      'listen_port': singboxPort,
      'udp': udp,
    },
  ],
  'outbounds': [outbound],
  'route': {'final': 'server'},
};

Map<String, dynamic> _tuic(TuicSettings c) => _base(
  udp: true,
  outbound: {
    'type': 'tuic',
    'tag': 'server',
    'server': c.server.trim(),
    'server_port': c.port,
    'uuid': c.uuid.trim(),
    'password': c.password,
    'congestion_control': c.congestion,
    'udp_relay_mode': c.udpRelayMode,
    'tls': {
      'enabled': true,
      'server_name': c.sni.trim().isEmpty ? c.server.trim() : c.sni.trim(),
      'insecure': c.allowInsecure,
      // TUIC speaks QUIC: h3 is its ALPN.
      'alpn': ['h3'],
    },
  },
);

Map<String, dynamic> _anytls(AnytlSettings c) => _base(
  udp: false,
  outbound: {
    'type': 'anytls',
    'tag': 'server',
    'server': c.server.trim(),
    'server_port': c.port,
    'password': c.password,
    'tls': {
      'enabled': true,
      'server_name': c.sni.trim().isEmpty ? c.server.trim() : c.sni.trim(),
      'insecure': c.allowInsecure,
    },
  },
);
