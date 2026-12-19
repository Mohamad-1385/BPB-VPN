import '../../proxy_uri.dart';
import '../context.dart';
import '../models.dart';
import 'assemble.dart';
import 'chain.dart';
import 'constants.dart';

/// The subscription connection itself: the proxy outbound is the picked share link — the
/// fastest server from the last live ping (AppState prepares it before the build) —
/// dialed directly, with the selected chain exit still riding on top.
Future<XrayBuild> _buildSubscription(XrayContext ctx) async {
  final rt = ctx.profile.realtime;
  var link = rt.selected.trim();
  if (link.isEmpty && rt.links.isNotEmpty) link = rt.links.first;
  if (link.isEmpty) {
    throw StateError(
      'No servers yet: refresh the subscription in Settings first.',
    );
  }
  final ProxyUri p;
  try {
    p = ProxyUri.parse(link);
  } on FormatException catch (e) {
    throw StateError('Bad subscription server: ${e.message}');
  }
  return assemble(
    ctx,
    outbounds: [
      ...chainOutbounds(ctx),
      proxyOutbound(p, tag: 'proxy'),
    ],
    isBalancer: false,
    outboundAddrs: [p.server],
  );
}

/// The Realtime subscription type: the picked share link, dialed as any direct server.
Future<XrayBuild> buildRealtime(XrayContext ctx) => _buildSubscription(ctx);

/// The DNS Path type: the same live subscription dial, plus the local DoH engine config
/// (`bpbDnsEngine`) that the Go core (core/dnsengine) starts next to Xray — the DNS
/// server for it is added in buildDns, so resolution rides the encrypted path.
Future<XrayBuild> buildDnsPath(XrayContext ctx) async {
  final build = await _buildSubscription(ctx);
  return XrayBuild(
    {
      ...build.config,
      'bpbDnsEngine': {
        'listen': '127.0.0.1:$dnsEnginePort',
        'servers': [
          'https://cloudflare-dns.com/dns-query',
          'https://dns.google/dns-query',
        ],
      },
    },
    probeOutboundTag: build.probeOutboundTag,
  );
}
