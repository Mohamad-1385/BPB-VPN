import '../../proxy_uri.dart';
import '../context.dart';
import '../models.dart';
import 'assemble.dart';
import 'chain.dart';

/// The Realtime subscription type: the proxy outbound is the picked share link — the
/// fastest server from the last live ping (AppState prepares it before the build) —
/// dialed directly, with the selected chain exit still riding on top.
Future<XrayBuild> buildRealtime(XrayContext ctx) async {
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
