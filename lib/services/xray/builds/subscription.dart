import '../../proxy_uri.dart';
import '../context.dart';
import '../models.dart';
import '../outbounds.dart' as outbound;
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

/// Builds the Premium / Auto pool: the top-ranked subscription links as `proxy-0…N`
/// outbounds under the leastPing balancer with the burst observatory (Xray probes them
/// and switches on its own when the current one dies), plus the local DoH engine and
/// the path-guard health endpoint — the no-drop, no-config connection.
Future<XrayBuild> buildPremium(XrayContext ctx) async {
  final rt = ctx.profile.realtime;
  final pool = <String>[
    for (final link in rt.ranked)
      if (link.trim().isNotEmpty) link,
  ];
  // Before the first ranking exists: the picked link, then the fetched list.
  if (pool.isEmpty) {
    for (final link in [rt.selected, ...rt.links]) {
      if (link.trim().isNotEmpty && !pool.contains(link)) pool.add(link);
      if (pool.length >= 8) break;
    }
  }
  if (pool.isEmpty) {
    throw StateError(
      'No servers yet: refresh the subscription in Settings first.',
    );
  }
  final outbounds = <outbound.Outbound>[];
  final addrs = <String>[];
  final endpoints = <(String, int)>[];
  for (final link in pool) {
    final ProxyUri p;
    try {
      p = ProxyUri.parse(link);
    } on FormatException {
      continue;
    }
    outbounds.add(proxyOutbound(p, tag: 'proxy-${outbounds.length}'));
    addrs.add(p.server);
    endpoints.add((p.server, p.port));
    if (outbounds.length >= 8) break;
  }
  if (outbounds.isEmpty) {
    throw StateError('No usable servers in the subscription ranking.');
  }
  final build = await assemble(
    ctx,
    outbounds: [...chainOutbounds(ctx), ...outbounds],
    isBalancer: true,
    balancerFallback: 'proxy-0',
    outboundAddrs: addrs,
  );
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
      'bpbPathGuard': {
        'listen': '127.0.0.1:$pathGuardPort',
        'intervalMs': 15000,
        'targets': [
          for (var i = 0; i < endpoints.length; i++)
            {
              'tag': 'proxy-$i',
              'host': endpoints[i].$1,
              'port': endpoints[i].$2,
            },
        ],
      },
    },
    probeOutboundTag: build.probeOutboundTag,
  );
}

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
