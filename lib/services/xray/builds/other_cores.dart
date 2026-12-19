import '../context.dart';
import '../models.dart';
import '../outbounds.dart' as outbound;
import 'assemble.dart';
import 'chain.dart';
import 'constants.dart';

/// Psiphon / Tor type: the proxy is a socks outbound to the exit process, which connects to its
/// servers (Tor: its bridges) by itself, outside the VPN like the rest of the app.
Future<XrayBuild> buildPsiphonTor(XrayContext ctx) => assemble(
  ctx,
  outbounds: [
    outbound.Socks(tag: 'proxy', address: '127.0.0.1', port: exitPort),
  ],
  isBalancer: false,
  outboundAddrs: const [],
);

/// TUIC / AnyTLS: Xray's proxy outbound is the local sing-box SOCKS, which dials the
/// server (see core/singbox and lib/services/singbox/config.dart).
Future<XrayBuild> buildSingbox(XrayContext ctx) {
  final configured = ctx.mode == ConnectionMode.tuic
      ? ctx.profile.tuic.isConfigured
      : ctx.profile.anytls.isConfigured;
  if (!configured) {
    throw StateError(
      ctx.mode == ConnectionMode.tuic
          ? 'Configure a TUIC server first from the home card.'
          : 'Configure an AnyTLS server first from the home card.',
    );
  }
  return assemble(
    ctx,
    outbounds: [
      ...chainOutbounds(ctx),
      outbound.Socks(tag: 'proxy', address: '127.0.0.1', port: singboxPort),
    ],
    isBalancer: false,
    outboundAddrs: const [],
  );
}

/// SSH connection: route traffic through its local SOCKS, using the selected exit (if any).
Future<XrayBuild> buildSsh(XrayContext ctx) {
  if (!ctx.profile.ssh.isConfigured) {
    throw StateError('Configure an SSH server first in Settings → SSH.');
  }
  return assemble(
    ctx,
    outbounds: [
      ...chainOutbounds(ctx),
      outbound.Socks(tag: 'proxy', address: '127.0.0.1', port: sshPort),
    ],
    isBalancer: false,
    outboundAddrs: const [],
  );
}
