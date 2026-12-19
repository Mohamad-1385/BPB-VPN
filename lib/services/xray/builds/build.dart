import '../context.dart';
import '../models.dart';
import '../selection.dart';
import 'chain.dart';
import 'other_cores.dart';
import 'masque.dart';
import 'server.dart';
import 'serverless.dart';
import 'subscription.dart';
import 'warp.dart';
import 'vless.dart';

/// Serverless, SSH SOCKS, an exit process, or a Best Ping balancer over every worker
/// address / port (or WARP / MASQUE endpoint). [variant] picks Worker's and WARP's config.
Future<XrayBuild> buildConnection(
  XrayContext ctx,
  ConnectionVariant variant,
) async {
  final mode = ctx.mode;
  if (mode == ConnectionMode.serverless) {
    return switch (serverlessModeOf(ctx.device)) {
      ServerlessMode.domainFronting => buildDomainFronting(ctx),
      ServerlessMode.dns => buildServerlessDns(ctx),
      ServerlessMode.packet => buildServerlessPacket(ctx),
    };
  }
  if (ctx.exitType) {
    if (mode == ConnectionMode.tor &&
        ctx.device.torBridge == 'custom' &&
        ctx.profile.tor.bridges.isEmpty) {
      throw StateError('Add your bridges in Settings → Tor first.');
    }
    return buildPsiphonTor(ctx);
  }
  if (mode == ConnectionMode.masque) {
    return buildMasque(ctx, masqueVariantOf(ctx.device));
  }
  if (mode.isWarp) {
    return buildWarp(ctx, variant == ConnectionVariant.obfuscated);
  }
  if (mode == ConnectionMode.ssh) return buildSsh(ctx);
  if (mode == ConnectionMode.tuic || mode == ConnectionMode.anytls) {
    return buildSingbox(ctx);
  }
  if (mode == ConnectionMode.realtime) return buildRealtime(ctx);
  // DNS Path: the same live subscription, with the local DoH engine on top.
  if (mode == ConnectionMode.dnsPath) return buildDnsPath(ctx);
  // Premium / Auto: the ranked pool under the leastPing balancer + both engines.
  if (mode == ConnectionMode.premium || mode == ConnectionMode.auto) {
    return buildPremium(ctx);
  }
  // Instant / Free dial the picked link like Realtime (their prep differs, not the build).
  if (mode == ConnectionMode.instant || mode == ConnectionMode.free) {
    return buildRealtime(ctx);
  }
  if (mode.isDirectServer) return buildServerConnection(ctx);

  final worker = ctx.worker;
  if (worker == null || ctx.uuid == null) {
    throw StateError('Deploy or select a worker first');
  }
  final chain = chainOutbounds(ctx);

  if (variant == ConnectionVariant.browserDialer) {
    return buildVlessBrowserDialer(ctx, worker, chain);
  }
  return buildVlessBestPing(
    ctx,
    worker,
    variant == ConnectionVariant.fragment,
    chain,
  );
}
