import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../models/settings.dart';
import '../services/chain_proxy.dart';
import '../services/proxy_uri.dart';
import '../services/my_ip.dart';
import '../services/xray/models.dart';
import '../state/app_state.dart';
import 'chip_menu.dart';
import 'server_config_page.dart';
import 'theme.dart';

/// The connection's settings, above the status card: its type and mode, and where traffic
/// leaves for the internet (the connection itself, the chain proxy, or Psiphon / Tor in a
/// chosen region).
class ConnectionCard extends StatelessWidget {
  const ConnectionCard({super.key});

  static const _rowAnimation = Duration(milliseconds: 250);

  /// What the exit carries: the worker relays only TCP, Tor too; WARP, MASQUE and Psiphon also
  /// UDP; the chain proxy depends on its protocol ([ChainInfo.carries]).
  static List<String> _transports(
    ExitNode node,
    ConnectionMode mode, {
    required ChainProxy? chain,
  }) => switch (node) {
    ExitNode.worker => switch (mode) {
      ConnectionMode.worker => const ['TCP'],
      ConnectionMode.ssh => const ['TCP'],
      ConnectionMode.warp ||
      ConnectionMode.masque ||
      ConnectionMode.shadowsocks ||
      ConnectionMode.trojan ||
      ConnectionMode.hysteria2 ||
      ConnectionMode.reality ||
      ConnectionMode.wireguard ||
      ConnectionMode.xdrive ||
      ConnectionMode.tuic ||
      ConnectionMode.realtime ||
      ConnectionMode.dnsPath ||
      ConnectionMode.auto ||
      ConnectionMode.premium ||
      ConnectionMode.instant ||
      ConnectionMode.free => const ['TCP', 'UDP'],
      ConnectionMode.anytls => const ['TCP'],
      _ => const [],
    },
    ExitNode.chain =>
      chain == null ? const [] : ChainInfo.of(chain.link)?.carries ?? const [],
    ExitNode.psiphon => const ['TCP', 'UDP'],
    ExitNode.tor => const ['TCP'],
  };

  static String _regionLabel(String code) => code.isEmpty
      ? 'Fastest'
      : '${countryFlag(code)} ${exitRegions[code] ?? code}';

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final exit = state.exitNode;
    final isServerlessDns =
        state.mode == ConnectionMode.serverless &&
        state.serverlessMode == ServerlessMode.dns;
    // The standalone Psiphon and Tor types have no exit node to choose: only region can change.
    final hasExitNode =
        state.mode != ConnectionMode.psiphon &&
        state.mode != ConnectionMode.tor &&
        !isServerlessDns;
    final nodes = switch (state.mode) {
      ConnectionMode.serverless => state.serverlessMode ==
              ServerlessMode.domainFronting
          ? [ExitNode.worker, ExitNode.psiphon]
          : [ExitNode.worker, ExitNode.psiphon, ExitNode.tor],
      // The chain proxy is an exit node once there's one the type can carry (Settings → Chain proxies).
      _ => [
        for (final n in ExitNode.values)
          if (n != ExitNode.chain || state.usableChains.isNotEmpty) n,
      ],
    };
    final chain = state.exitChain;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Container(
        decoration: glassDecoration(scheme, radius: kHeroRadius),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Row(
                  icon: Symbols.category_rounded,
                  label: 'Connection',
                  selector: _TypeSelector(),
                ),
                // One tap: the best-measured type with the fastest path, then connect.
                AnimatedSize(
                  duration: _rowAnimation,
                  curve: Curves.easeInOut,
                  alignment: Alignment.topCenter,
                  child: !state.isBusy
                      ? _Row(
                          icon: Symbols.electric_bolt_rounded,
                          label: 'Auto',
                          selector: FilledButton.tonalIcon(
                            onPressed: state.connectFastest,
                            icon: const Icon(
                              Symbols.electric_bolt_rounded,
                              size: 16,
                            ),
                            label: const Text('Fastest'),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                            ),
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
            // The direct server types: the server this type dials, with a shortcut to edit it.
            AnimatedSize(
              duration: _rowAnimation,
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: state.mode.isDirectServer
                  ? const _Row(
                      icon: Symbols.dns_rounded,
                      label: 'Server',
                      selector: _ServerShortcut(),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            // The variant (Worker, WARP, MASQUE), Serverless's mode or Tor's bridges.
            AnimatedSize(
              duration: _rowAnimation,
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: state.hasModeOption
                  ? const _Row(
                      icon: Symbols.instant_mix_rounded,
                      label: 'Mode',
                      selector: _ModeSelector(),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            AnimatedSize(
              duration: _rowAnimation,
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: hasExitNode
                  ? _Row(
                      icon: Symbols.exit_to_app_rounded,
                      label: 'Exit Node',
                      selector: ChipMenu(
                        values: nodes,
                        selected: exit,
                        label: (n) => switch (n) {
                          ExitNode.worker => 'Default',
                          ExitNode.chain => 'Chain',
                          ExitNode.psiphon => 'Psiphon',
                          ExitNode.tor => 'Tor',
                        },
                        badges: (n) => _transports(n, state.mode, chain: chain),
                        onSelected: state.setExitNode,
                        enabled: !state.isBusy && nodes.length > 1,
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            // Location: the exit country, on every type, before connecting. Choosing a
            // country on an engine without regions switches this type to Psiphon first.
            AnimatedSize(
              duration: _rowAnimation,
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: !isServerlessDns
                  ? _Row(
                      icon: Symbols.location_on_rounded,
                      label: 'Location',
                      selector: ChipMenu(
                        values: ['', ...state.locationOptions],
                        selected: state.device.exitRegion,
                        label: _regionLabel,
                        onSelected: state.setExitLocation,
                        enabled: !state.isBusy,
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            // The chain proxy this type exits through: names, with their tags in the open menu.
            AnimatedSize(
              duration: _rowAnimation,
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: exit == ExitNode.chain && chain != null
                  ? _Row(
                      icon: Symbols.link_rounded,
                      label: 'Chain',
                      selector: ChipMenu(
                        values: state.usableChains,
                        selected: chain,
                        label: (c) => c.name,
                        subtitleBadges: (c) =>
                            ChainInfo.of(c.link)?.tags ?? const [],
                        onSelected: state.setExitChain,
                        enabled: !state.isBusy && state.usableChains.length > 1,
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Label ········ [chip ▾]".
class _Row extends StatelessWidget {
  final IconData icon;
  final String label;
  final Widget selector;
  const _Row({required this.icon, required this.label, required this.selector});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Text(
            label,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          selector,
        ],
      ),
    );
  }
}

/// The current type's server (`host:port`, or "Set up" when it has none yet); opens its
/// settings page.
class _ServerShortcut extends StatelessWidget {
  const _ServerShortcut();

  static String _summary(ConnectionMode mode, Profile profile) {
    final (server, port) = switch (mode) {
      ConnectionMode.shadowsocks => (
        profile.shadowsocks.server,
        profile.shadowsocks.port,
      ),
      ConnectionMode.trojan => (profile.trojan.server, profile.trojan.port),
      ConnectionMode.hysteria2 => (
        profile.hysteria2.server,
        profile.hysteria2.port,
      ),
      ConnectionMode.reality => (profile.reality.server, profile.reality.port),
      ConnectionMode.wireguard => (
        profile.wireguard.server,
        profile.wireguard.port,
      ),
      ConnectionMode.xdrive => (profile.xdrive.server, profile.xdrive.port),
      ConnectionMode.tuic => (profile.tuic.server, profile.tuic.port),
      ConnectionMode.anytls => (profile.anytls.server, profile.anytls.port),
      ConnectionMode.realtime ||
      ConnectionMode.dnsPath ||
      ConnectionMode.auto ||
      ConnectionMode.premium ||
      ConnectionMode.instant ||
      ConnectionMode.free => _realtimeServer(profile),
      _ => ('', 0),
    };
    return server.trim().isEmpty ? 'Set up' : '${server.trim()}:$port';
  }

  /// The subscription's picked server (the fastest from the last live ping).
  static (String, int) _realtimeServer(Profile profile) {
    final link = profile.realtime.selected.trim();
    if (link.isEmpty) return ('', 0);
    try {
      final p = ProxyUri.parse(link);
      return (p.server, p.port);
    } on FormatException {
      return ('', 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return FilledButton.tonal(
      onPressed: state.isBusy
          ? null
          : () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ServerConfigPage(mode: state.mode),
              ),
            ),
      child: Text(
        _summary(state.mode, state.profile),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// Connection types. Every type except Serverless uses an Xray core outbound.
class _TypeSelector extends StatelessWidget {
  const _TypeSelector();

  static String _protocol(ConnectionMode m) => switch (m) {
    ConnectionMode.worker => 'VLESS/WS',
    ConnectionMode.warp => 'WireGuard',
    // CONNECT-IP over HTTP/2 or 3: HTTPS either way.
    ConnectionMode.masque => 'HTTPS',
    ConnectionMode.serverless => 'Direct',
    ConnectionMode.ssh => 'SSH',
    // Psiphon's tunnels are all SSH based, under various obfuscation layers.
    ConnectionMode.psiphon => 'SSH',
    ConnectionMode.tor => 'Onion',
    ConnectionMode.shadowsocks => 'SS',
    ConnectionMode.trojan => 'TLS',
    ConnectionMode.hysteria2 => 'QUIC',
    ConnectionMode.reality => 'Reality',
    ConnectionMode.wireguard => 'UDP',
    ConnectionMode.xdrive => 'XDRIVE',
    ConnectionMode.tuic => 'TUIC',
    ConnectionMode.anytls => 'AnyTLS',
    ConnectionMode.realtime => 'SUB',
    ConnectionMode.dnsPath => 'DNS',
    ConnectionMode.auto => 'AUTO',
    ConnectionMode.premium => 'PRM',
    ConnectionMode.instant => 'FAST',
    ConnectionMode.free => 'FREE',
  };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ChipMenu(
      // Only what's installed (see AppState.availableModes).
      values: state.availableModes,
      selected: state.mode,
      label: (m) => m.label,
      badges: (m) => [_protocol(m)],
      onSelected: state.setMode,
      enabled: !state.isBusy,
    );
  }
}

/// Serverless: Packet or Domain Fronting. Tor: bridges. MASQUE: mode. Worker / WARP: variant.
class _ModeSelector extends StatelessWidget {
  const _ModeSelector();

  /// Domain Fronting needs its CA installed: until it exists, choosing it asks first.
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.mode == ConnectionMode.masque) {
      return ChipMenu(
        values: MasqueVariant.values,
        selected: state.masqueVariant,
        label: (v) => v.label(state.profile.masque.transport == 'h3'),
        onSelected: state.setMasqueVariant,
        enabled: !state.isBusy,
      );
    }
    if (state.mode == ConnectionMode.tor) {
      // Direct, Tor's built-in bridges of a transport, or the custom bridges from Settings → Tor.
      return ChipMenu(
        values: torBridges.keys.toList(),
        selected: state.device.torBridge,
        label: (v) {
          final count = state.profile.tor.bridges.length;
          return v == 'custom' && count > 0
              ? 'Custom bridges ($count)'
              : torBridges[v] ?? v;
        },
        onSelected: state.setTorBridge,
        enabled: !state.isBusy,
      );
    }
    if (state.mode == ConnectionMode.serverless) {
      return ChipMenu(
        values: ServerlessMode.values,
        selected: state.serverlessMode,
        label: (v) => v.label,
        onSelected: state.setServerlessMode,
        enabled: !state.isBusy,
      );
    }
    return ChipMenu(
      values: ConnectionVariant.of(state.mode),
      selected: state.variant,
      label: (v) => v.label(state.mode),
      onSelected: state.setVariant,
      enabled: !state.isBusy,
    );
  }
}
