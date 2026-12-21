import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/cf_account.dart';
import '../models/settings.dart';
import '../models/theme_color.dart';
import '../services/cloudflare_api.dart';
import '../services/builtin_pool.dart';
import '../services/geo_assets.dart';
import '../services/geo_country.dart';
import '../services/psiphon_regions.dart';
import '../services/local_proxy.dart';
import '../services/masque.dart';
import '../services/mitm_ca.dart';
import '../services/cloudflare_client.dart';
import '../services/my_ip.dart';
import '../services/net_errors.dart';
import '../services/singbox/config.dart';
import '../services/subscription.dart';
import '../services/tor_bridges.dart';
import '../services/updates.dart';
import '../services/vpn_channel.dart';
import '../services/warp.dart';
import '../services/xray/builds/constants.dart';
import '../services/xray/models.dart';
import '../services/xray/xray_config_builder.dart';

/// The app's state. Settings live in three stores (see models/settings.dart): the profile,
/// [device] (this phone only) and secrets (the Cloudflare accounts with their tokens, UUIDs
/// and deployments, encrypted). Each deployment has its own VLESS settings.
class AppState extends ChangeNotifier {
  static const _kProfile = 'profile';
  static const _kDevice = 'device';
  static const _kSecretAccounts = 'cloudflareAccounts';

  /// In the core's error when the SSH server presents a different key than the remembered one.
  static const _sshKeyChanged = 'host key changed';

  late SharedPreferences _prefs;
  final _secrets = const FlutterSecureStorage();

  /// The stored profile, without the VLESS part (that's each deployment's).
  Profile _stored = const Profile();
  Profile? _profile;

  /// How configs are built: the stored profile with the selected deployment's VLESS settings.
  Profile get profile => _profile ??= _stored.updated('vless', vless.toJson());

  DeviceSettings device = const DeviceSettings();

  /// Cloudflare accounts saved on this device, each with the deployments this install made in
  /// it (secret: tokens and UUIDs).
  List<SavedCfAccount> cfAccounts = [];

  /// Every deployment of the accounts in use: those with both Workers and Pages deployed.
  List<({SavedCfAccount account, Deployment deployment})> get deployments => [
    for (final a in cfAccounts.where((a) => a.isComplete))
      for (final d in a.deployments) (account: a, deployment: d),
  ];

  /// How [DeviceSettings.deployment] names a deployment.
  static String deploymentKey(SavedCfAccount a, Deployment d) =>
      '${a.id}/${d.type.name}';

  /// The deployment Worker mode connects to and Settings → VLESS edits (the first by default).
  ({SavedCfAccount account, Deployment deployment})? get selected {
    final all = deployments;
    return all
            .where(
              (e) =>
                  deploymentKey(e.account, e.deployment) == device.deployment,
            )
            .firstOrNull ??
        all.firstOrNull;
  }

  void selectDeployment(SavedCfAccount a, Deployment d) =>
      write('device.deployment', deploymentKey(a, d));

  /// Uses [a], with the same deployment type as now when it has one.
  void selectAccount(SavedCfAccount a) => selectDeployment(
    a,
    a.deployment(selected?.deployment.type ?? WorkerType.workers) ??
        a.deployments.first,
  );

  /// The selected deployment's VLESS settings.
  VlessSettings get vless =>
      selected?.deployment.vless ?? const VlessSettings();

  /// The selected deployment, as configs use it.
  ActiveWorker? get worker {
    final s = selected;
    if (s == null) return null;
    final d = s.deployment;
    return ActiveWorker(
      accountId: s.account.id,
      name: d.name,
      type: d.type,
      host: d.host,
      customDomain: d.customDomain,
    );
  }

  /// The selected deployment's VLESS UUID.
  String? get workerUuid => selected?.account.uuid;

  /// Default private DoH endpoints used before the DNS settings page has saved selections.
  List<String> get defaultPrivateDnsServers {
    if (profile.serverless.dnsSettings.fakeSniServers) return const [];
    final current = selected;
    final id = workerUuid;
    if (current == null || id == null) return const [];
    final customDomain = worker?.customDomain;
    return {
      for (final entry in deployments.where(
        (entry) => entry.account.id == current.account.id,
      ))
        'https://${entry.deployment.host}/$id',
      if (customDomain != null) 'https://$customDomain/$id',
    }.toList();
  }

  /// App theme colour and light/dark mode. Separate notifiers so only the theme rebuilds.
  final themeColor = ValueNotifier(ThemeColor.blue);
  final themeMode = ValueNotifier(ThemeMode.system);

  VpnStatus status = VpnStatus.disconnected;
  String? error;
  DateTime? connectedAt;

  /// Settings changed while connected; reconnect to apply them.
  bool needsReconnect = false;

  /// What the Psiphon / Tor exit is doing (progress while connecting, or reconnecting).
  String? exitDetail;

  /// The setup wizard is installing or showing its last page: keep it on screen even
  /// though a worker now exists.
  bool setupInProgress = false;

  /// Whether the app still needs the setup wizard: never finished (installs from before the
  /// flag count as finished when they have a deployment), or showing its last page.
  bool get needsSetup =>
      (!device.setupDone && deployments.isEmpty) || setupInProgress;

  /// Marks the wizard finished and leaves it.
  void finishSetup() {
    setupInProgress = false;
    write('device.setupDone', true);
  }

  void setSetupInProgress(bool value) {
    if (setupInProgress == value) return;
    setupInProgress = value;
    notifyListeners();
  }

  int upSpeed = 0;
  int downSpeed = 0;

  /// Bytes sent/received since the current connection started.
  int totalUp = 0;
  int totalDown = 0;

  /// The 1 Hz traffic sample on its own listenable: the speed cards rebuild from this, so the
  /// once-a-second sample never rebuilds the rest of the home page through [AppScope].
  final ValueNotifier<({int up, int down, int totalUp, int totalDown})> traffic =
      ValueNotifier((up: 0, down: 0, totalUp: 0, totalDown: 0));

  void _publishTraffic() => traffic.value = (
    up: upSpeed,
    down: downSpeed,
    totalUp: totalUp,
    totalDown: totalDown,
  );

  int? pingMs;
  bool pinging = false;

  /// The last tunnel latency measured per type (ms), for [connectFastest].
  final Map<ConnectionMode, int> modeLatency = {};

  /// Exit IPs seen by Cloudflare-hosted and other sites (while connected).
  MyIps? myIps;
  bool loadingIps = false;

  /// This phone's address on Wi-Fi / hotspot / USB tethering (null on mobile data only).
  String? lanIp;

  /// Workers requests in the last 24 hours for the active worker's account.
  ({int total, int worker})? usage;
  bool loadingUsage = false;
  String? usageError;

  StreamSubscription<VpnStateEvent>? _stateSub;
  Timer? _trafficTimer;
  Timer? _lanTimer;

  bool get isConnected => status == VpnStatus.connected;
  bool get isBusy =>
      status == VpnStatus.connecting || status == VpnStatus.disconnecting;

  // region connection type

  /// The connection types that can be used: Worker with an account that has both deployments,
  /// WARP / MASQUE once registered, SSH when configured; Psiphon, Tor and Serverless always.
  List<ConnectionMode> get availableModes => [
    for (final m in const [
      ConnectionMode.worker,
      // One zero-config type: Premium rides the prepared subscription pool —
      // the fastest of the family. Auto / Instant / Free were cut (the same
      // pool, the same servers); stored picks migrate to Premium in [mode].
      ConnectionMode.premium,
      ConnectionMode.realtime,
      ConnectionMode.dnsPath,
      ConnectionMode.masque,
      ConnectionMode.warp,
      ConnectionMode.hysteria2,
      ConnectionMode.tuic,
      ConnectionMode.anytls,
      ConnectionMode.reality,
      ConnectionMode.trojan,
      ConnectionMode.shadowsocks,
      ConnectionMode.wireguard,
      ConnectionMode.xdrive,
      ConnectionMode.psiphon,
      ConnectionMode.tor,
      ConnectionMode.ssh,
      ConnectionMode.serverless,
    ])
      if (switch (m) {
        ConnectionMode.worker => deployments.isNotEmpty,
        ConnectionMode.warp => profile.warp.account != null,
        ConnectionMode.masque => profile.masque.account != null,
        ConnectionMode.ssh => profile.ssh.isConfigured,
        ConnectionMode.realtime => profile.realtime.isConfigured,
        // DNS Path / Premium / Instant share the subscription settings with Realtime;
        // Auto and Free never need one (Psiphon fallback / the baked pool).
        ConnectionMode.dnsPath ||
        ConnectionMode.premium ||
        ConnectionMode.instant => profile.realtime.isConfigured,
        ConnectionMode.hysteria2 => profile.hysteria2.isConfigured,
        ConnectionMode.tuic => profile.tuic.isConfigured,
        ConnectionMode.anytls => profile.anytls.isConfigured,
        ConnectionMode.reality => profile.reality.isConfigured,
        ConnectionMode.trojan => profile.trojan.isConfigured,
        ConnectionMode.shadowsocks => profile.shadowsocks.isConfigured,
        ConnectionMode.wireguard => profile.wireguard.isConfigured,
        ConnectionMode.xdrive => profile.xdrive.isConfigured,
        _ => true,
      })
        m,
  ];

  /// The chosen type, or the first available one when it can't be used (yet).
  ConnectionMode get mode {
    var chosen =
        ConnectionMode.values.asNameMap()[device.connectionType] ??
        ConnectionMode.worker;
    // Auto / Instant / Free were cut (they ride Premium's pool): a stored pick
    // from an older install lands on Premium instead of the first entry.
    chosen = switch (chosen) {
      ConnectionMode.auto ||
      ConnectionMode.instant ||
      ConnectionMode.free =>
        ConnectionMode.premium,
      _ => chosen,
    };
    final available = availableModes;
    return available.contains(chosen) ? chosen : available.first;
  }

  /// Types with a Mode row on the home page: Worker's and WARP's variant, Serverless's mode or
  /// Tor's bridge.
  bool get hasModeOption =>
      mode.hasVariants ||
      mode == ConnectionMode.masque ||
      mode == ConnectionMode.serverless ||
      mode == ConnectionMode.tor;

  /// The current type's variant (Worker and WARP; [ConnectionVariant.normal] for the others).
  ConnectionVariant get variant {
    final name = switch (mode) {
      ConnectionMode.worker => device.workerVariant,
      ConnectionMode.warp => device.warpVariant,
      _ => null,
    };
    return ConnectionVariant.values.asNameMap()[name] ??
        ConnectionVariant.normal;
  }

  /// Proxy mode: only the local SOCKS/HTTP proxy, no VPN.
  bool get proxyMode => device.appMode == AppMode.proxy;

  void setMode(ConnectionMode value) =>
      write('device.connection.type', value.name);

  /// Switches the current type's (Worker / WARP) variant.
  void setVariant(ConnectionVariant value) {
    if (!mode.hasVariants) return;
    write('device.connection.${mode.name}Variant', value.name);
  }

  MasqueVariant get masqueVariant => XrayConfigBuilder.masqueVariantOf(device);

  void setMasqueVariant(MasqueVariant value) =>
      write('device.connection.masqueVariant', value.name);

  ServerlessMode get serverlessMode =>
      XrayConfigBuilder.serverlessModeOf(device);

  void setServerlessMode(ServerlessMode value) =>
      write('device.connection.serverlessMode', value.name);

  /// Domain Fronting's CA files (bpb-cert.crt / .key) are on this device.
  Future<bool> hasMitmCa() => VpnChannel.mitmCaExists();

  /// Creates Domain Fronting's CA on first use, then opens Android's CA install. Returns where
  /// bpb-cert.crt was saved (Android 11+), or null.
  Future<String?> installMitmCa() async {
    if (!await VpnChannel.mitmCaExists()) {
      await VpnChannel.saveMitmCa(await Isolate.run(MitmCa.generate));
    }
    return VpnChannel.installMitmCa();
  }

  void setAppMode(AppMode value) => write('device.appMode', value.name);

  /// The exit node in use with the current type (chosen per type; Serverless has no chain proxy).
  ExitNode get exitNode =>
      XrayConfigBuilder.exitFor(mode, device, profile.chains);

  void setExitNode(ExitNode value) =>
      write('device.exit.nodes.${mode.name}', value.name);

  /// The chain proxies the current type can carry, and the one it exits through.
  List<ChainProxy> get usableChains =>
      XrayConfigBuilder.chainsFor(mode, profile.chains);
  ChainProxy? get exitChain =>
      XrayConfigBuilder.chainFor(mode, device, profile.chains);

  void setExitChain(ChainProxy chain) =>
      write('device.exit.chains.${mode.name}', chain.id);

  /// Adds chain proxies (Settings → Chain proxies).
  void addChains(List<ChainProxy> chains) => write('chains', [
    for (final c in [...profile.chains, ...chains]) c.toJson(),
  ]);

  void deleteChain(ChainProxy chain) => write('chains', [
    for (final c in profile.chains)
      if (c.id != chain.id) c.toJson(),
  ]);

  void setChainMultiplex(ChainProxy chain, bool enabled) => write('chains', [
    for (final c in profile.chains)
      (c.id == chain.id ? c.copyWith(multiplex: enabled) : c).toJson(),
  ]);

  /// [region]: an exitRegions code, or empty for the fastest (any region).
  void setExitRegion(String region) => write('device.exit.region', region);

  /// The Location row's choice: a stored exit-country preference for every mode.
  /// Region-capable exits (Psiphon / Tor) honour it whenever they are the exit;
  /// other exits keep their own path. Setting it never switches the engine.
  void setExitLocation(String code) => setExitRegion(code);

  /// Tor type: a torBridges name.
  void setTorBridge(String bridge) =>
      write('device.connection.torBridge', bridge);

  void setThemeColor(ThemeColor value) =>
      write('device.theme.color', value.name);

  void setThemeMode(ThemeMode value) => write('device.theme.mode', value.name);

  // endregion

  // region configs

  XrayConfigBuilder get builder => XrayConfigBuilder(
    profile,
    device,
    worker: worker,
    uuid: workerUuid,
    defaultPrivateDnsServers: defaultPrivateDnsServers,
  );

  /// Builds the config used for both display and connection startup.
  Future<XrayBuild> buildConfig() => builder.build(mode, variant: variant);

  // endregion

  // region init

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _stored = Profile.fromJson(_decodeMap(_prefs.getString(_kProfile)))
        .updated('vless', null);
    device = DeviceSettings.fromJson(_decodeMap(_prefs.getString(_kDevice)));
    // The VPN / Proxy toggle was cut from the home page: an install left in
    // Proxy mode would have no way back, so it returns to VPN on startup.
    if (device.appMode == AppMode.proxy) setAppMode(AppMode.vpn);
    // The Location menu's working options (best-effort; the full menu shows
    // until these land). Read `_stored`, not [profile]: touching the getter
    // this early caches a profile built before the Cloudflare accounts load —
    // and with them the selected deployment's VLESS settings.
    unawaited(_refreshSubRegions(_stored.realtime.links));
    unawaited(_refreshPsiphonRegions());
    if (_prefs.containsKey('configOverrides')) {
      await _prefs.remove('configOverrides');
    }

    try {
      final accounts = await _secrets.read(key: _kSecretAccounts);
      if (accounts != null) {
        cfAccounts = (jsonDecode(accounts) as List)
            .whereType<Map>()
            .map((e) => SavedCfAccount.fromJson(Map<String, dynamic>.from(e)))
            .whereType<SavedCfAccount>()
            .toList();
      }
    } catch (_) {
      // Unreadable secrets (e.g. restored from another device): set up again.
    }
    _applyDeviceSideEffects();

    _stateSub = VpnChannel.states.listen(_onVpnState);
    CloudflareClient.tunnelPort = () => isConnected ? LocalProxy.port : null;
    notifyListeners();
    _redeployDue();
    unawaited(refreshUsage());
    unawaited(refreshLocalIps());
    _lanTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => refreshLocalIps(),
    );
  }

  static Map<String, dynamic> _decodeMap(String? raw) {
    if (raw == null) return {};
    try {
      final v = jsonDecode(raw);
      return v is Map ? Map<String, dynamic>.from(v) : {};
    } catch (_) {
      return {};
    }
  }

  var _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _stateSub?.cancel();
    _trafficTimer?.cancel();
    _guardTimer?.cancel();
    _pickWatchdog?.cancel();
    _lanTimer?.cancel();
    traffic.dispose();
    super.dispose();
  }

  // endregion

  // region reading and writing settings

  /// A setting by path: "device.…" reads [device], anything else [profile]
  /// (e.g. "vless.ech.enabled", the selected deployment's).
  Object? read(String path) => path.startsWith('device.')
      ? readPath(device.toJson(), path.substring(7))
      : readPath(profile.toJson(), path);

  String readString(String path) => '${read(path) ?? ''}';

  bool readBool(String path) => read(path) == true;

  int readInt(String path) => (read(path) as num?)?.toInt() ?? 0;

  List<String> readList(String path) =>
      (read(path) as List? ?? const []).map((e) => '$e').toList();

  /// Sets a setting by path (see [read]). Empty strings mean "not set".
  void write(String path, Object? value) {
    if (value is String && value.trim().isEmpty) value = null;
    if (path.startsWith('device.')) {
      _setDevice(
        device.updated(path.substring(7), value),
        reconnect: !path.startsWith('device.theme.'),
      );
    } else if (path.startsWith('vless.')) {
      _setVless(
        VlessSettings.parse(
          writePath(vless.toJson(), path.substring(6), value),
        ),
      );
    } else {
      _setProfile(profile.updated(path, value));
    }
  }

  /// Stores [value]; its VLESS part goes to the selected deployment.
  void _setProfile(Profile value) {
    _stored = value.updated('vless', null);
    _profile = null;
    _prefs.setString(_kProfile, jsonEncode(_stored.toSparseJson()));
    _markChangedWhileConnected();
    if (jsonEncode(value.vless.toJson()) != jsonEncode(vless.toJson())) {
      _setVless(value.vless);
    }
    notifyListeners();
  }

  /// Saves the selected deployment's VLESS settings. A new proxy IPs list or fallback website
  /// (its ENV) is deployed right away.
  void _setVless(VlessSettings value) {
    final s = selected;
    if (s == null) return;
    final old = s.deployment.vless;
    final envChanged =
        jsonEncode(old.proxyIps) != jsonEncode(value.proxyIps) ||
        old.fallbackUrl != value.fallbackUrl;
    _putDeployment(
      s.account,
      s.deployment.copyWith(vless: value, pending: envChanged ? true : null),
    );
    _markChangedWhileConnected();
    notifyListeners();
    if (envChanged) unawaited(redeploy(s.account, s.deployment.type));
  }

  void _setDevice(DeviceSettings value, {bool reconnect = true}) {
    device = value;
    _profile = null;
    _prefs.setString(_kDevice, jsonEncode(device.toSparseJson()));
    _applyDeviceSideEffects();
    if (reconnect) _markChangedWhileConnected();
    notifyListeners();
  }

  void _applyDeviceSideEffects() {
    LocalProxy.credentials = device.lanAuth;
    themeColor.value =
        ThemeColor.values.asNameMap()[device.themeColor] ?? ThemeColor.blue;
    themeMode.value =
        ThemeMode.values.asNameMap()[device.themeMode] ?? ThemeMode.system;
  }

  /// Defaults everywhere except the private parts and the configured clean IPs and endpoints.
  void resetSettings() {
    final current = profile;
    _setProfile(
      current
          .keepingPrivate(const Profile())
          .updated('vless.cleanIps', current.vless.cleanIps)
          .updated('warp.endpoints', current.warp.endpoints)
          .updated('masque.endpoints', current.masque.endpoints),
    );
  }

  void _markChangedWhileConnected() {
    if (status != VpnStatus.disconnected) needsReconnect = true;
  }

  // endregion

  // region settings file

  static const _settingsFileFormat = 'bpb-settings';

  /// A settings file to share: the profile (VLESS: the selected deployment's) without the
  /// private parts.
  String exportSettingsFile() => const JsonEncoder.withIndent('  ').convert({
    'format': _settingsFileFormat,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'profile': profile.toExportJson(),
  });

  /// Applies a file from [exportSettingsFile] (its VLESS settings to the selected deployment);
  /// the private parts and device settings stay. Throws [FormatException] if [text] isn't a
  /// settings file.
  void importSettingsFile(String text) {
    final Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException {
      throw const FormatException("This file isn't valid JSON.");
    }
    if (data is! Map ||
        data['format'] != _settingsFileFormat ||
        data['profile'] is! Map) {
      throw const FormatException("This isn't an Aether settings file.");
    }
    final imported = Profile.fromJson(
      Map<String, dynamic>.from(data['profile'] as Map),
    );
    _setProfile(profile.keepingPrivate(imported));
  }

  // endregion

  // region VPN

  void _onVpnState(VpnStateEvent event) {
    final wasConnected = status == VpnStatus.connected;
    final sameSession = connectedAt != null && connectedAt == event.connectedAt;
    status = event.status;
    error = event.error ?? _pendingError;
    connectedAt = event.connectedAt;
    exitDetail = event.detail;
    if (error != null && error!.contains(_sshKeyChanged) && profile.ssh.hostKey.isNotEmpty) {
      // The server presented another key (rebuilt or replaced): forget the old one, so the next
      // connection trusts the new key.
      _storeSshHostKey(null);
      error = "The SSH server's key changed. Connect again to trust the new key.";
    }
    if (status == VpnStatus.connected) {
      _startTrafficTimer();
      _pickWatchdog?.cancel();
      _pickWatchdog = null;
      _pickFails = 0;
      _workerWatchdog?.cancel();
      _workerWatchdog = null;
      final guardMode = startModeForGuard;
      if (guardMode != null) _startPathGuardSupervisor(guardMode);
      if (!wasConnected && !sameSession) {
        needsReconnect = false;
        totalUp = totalDown = 0;
        upSpeed = downSpeed = 0;
        _publishTraffic();
        if (mode == ConnectionMode.ssh) unawaited(_rememberSshHostKey());
        unawaited(testPing()); // first latency reading without a tap
        unawaited(refreshMyIps());
        unawaited(refreshUsage());
        _redeployDue(); // The API may only be reachable through the tunnel.
      }
    } else {
      _trafficTimer?.cancel();
      _guardTimer?.cancel();
      _guardTimer = null;
      if (status == VpnStatus.disconnected) {
        _pickWatchdog?.cancel();
        _pickWatchdog = null;
        _workerWatchdog?.cancel();
        _workerWatchdog = null;
      }
      upSpeed = downSpeed = 0;
      _publishTraffic();
      if (status == VpnStatus.disconnected) {
        pingMs = null;
        needsReconnect = false;
        unawaited(refreshMyIps()); // Fetch local ISP IP when disconnected
      }
    }
    notifyListeners();
  }

  /// Stores the SSH server's key, or forgets it with null. Not a setting the user changed, so it
  /// doesn't flag "reconnect needed" like [write] does.
  void _storeSshHostKey(String? key) {
    _stored = _stored.updated('ssh.hostKey', key);
    _profile = null;
    _prefs.setString(_kProfile, jsonEncode(_stored.toSparseJson()));
  }

  /// After connecting through SSH: remembers the server's key if none is remembered yet, so later
  /// connections only trust that server. The user never sees or edits it.
  Future<void> _rememberSshHostKey() async {
    if (profile.ssh.hostKey.isNotEmpty) return;
    try {
      final key = await VpnChannel.sshHostKey();
      if (key.isNotEmpty && profile.ssh.hostKey.isEmpty) _storeSshHostKey(key);
    } catch (_) {
      // The core is stopping; the next connection remembers it.
    }
  }

  /// The mode the path guard watches: only the pool types run one (set by
  /// [_start] on a successful connect).
  ConnectionMode? startModeForGuard;

  Timer? _guardTimer;
  var _guardBad = 0;
  var _guardErrors = 0;

  /// Path guard (core/pathguard): while Premium / Auto are connected, poll the
  /// engine's health endpoint; when the whole pool stops answering twice in a
  /// row, re-prep and reconnect onto a server that works — the cut-out-and-heal
  /// loop behind "no disconnects". The guard not running ends the polling.
  void _startPathGuardSupervisor(ConnectionMode m) {
    if (m != ConnectionMode.premium && m != ConnectionMode.auto) return;
    if (_guardTimer != null) return;
    _guardBad = 0;
    _guardErrors = 0;
    _guardTimer = Timer.periodic(const Duration(seconds: 20), (_) async {
      if (isBusy || status != VpnStatus.connected) return;
      final bool anyOk;
      try {
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
        final req = await client
            .getUrl(Uri.parse('http://127.0.0.1:$pathGuardPort/state'))
            .timeout(const Duration(seconds: 5));
        final resp = await req.close().timeout(const Duration(seconds: 5));
        final body = await utf8.decoder.bind(resp).join();
        client.close(force: true);
        final targets = (jsonDecode(body) as Map)['targets'];
        anyOk = targets is Map &&
            targets.values.any((t) => t is Map && t['ok'] == true);
        _guardErrors = 0;
      } catch (_) {
        // The engine isn't running (or the device is asleep): a few misses stop
        // the polling instead of erroring forever.
        if (++_guardErrors >= 3) {
          _guardTimer?.cancel();
          _guardTimer = null;
        }
        return;
      }
      if (anyOk) {
        _guardBad = 0;
        return;
      }
      if (++_guardBad >= 2) {
        _guardBad = 0;
        await reconnect(); // re-pings the pool and lands on a healthy server
      }
    });
  }

  void _startTrafficTimer() {
    _trafficTimer?.cancel();
    _trafficTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      try {
        final t = await VpnChannel.traffic();
        upSpeed = t.up;
        downSpeed = t.down;
        totalUp = t.totalUp;
        totalDown = t.totalDown;
        // Only the traffic cards listen to this; no global rebuild each second.
        _publishTraffic();
      } catch (_) {
        // Core stopping; ignore.
      }
    });
  }

  Future<void> toggle() =>
      status == VpnStatus.disconnected ? connect() : disconnect();

  Future<void> connect() async {
    if (isBusy) return;
    error = null;
    _pendingError = null;
    _pickFails = 0;
    _workerTries = 0;
    status = VpnStatus.connecting;
    notifyListeners();
    try {
      if (!await VpnChannel.prepare(vpn: !proxyMode)) {
        throw StateError('VPN permission denied');
      }
      // First WARP / MASQUE connection: register the account, which also gives its endpoints.
      final warp = profile.warp, masque = profile.masque;
      if (mode.isWarp && (warp.account == null || warp.endpoints.isEmpty)) {
        await renewWarpAccount();
      }
      if (mode == ConnectionMode.masque &&
          (masque.account == null || masque.endpoints.isEmpty)) {
        await renewMasqueAccount();
      }
      if (mode == ConnectionMode.serverless &&
          serverlessMode == ServerlessMode.domainFronting &&
          !await VpnChannel.mitmCaExists()) {
        throw StateError(
          'Install the MITM certificate first: Settings → Serverless.',
        );
      }
      final current = selected;
      if (mode == ConnectionMode.worker &&
          current != null &&
          current.deployment.version < CloudflareApi.minWorkerVersion) {
        if (isDeploying(current.account, current.deployment)) {
          throw StateError(
            'Worker is updating. Wait for the update to finish.',
          );
        }
        final err = deployErrors[deploymentKey(current.account, current.deployment)];
        throw StateError(
          err != null
              ? 'Worker update failed ($err). Update it first: Settings → Cloudflare accounts.'
              : 'Update the worker first: Settings → Cloudflare accounts.',
        );
      }
      await _start();
    } catch (e) {
      status = VpnStatus.disconnected;
      error = e is StateError ? e.message : '$e';
      notifyListeners();
    }
  }

  Future<void> disconnect() => VpnChannel.stop();

  Future<void> reconnect() async {
    if (status == VpnStatus.disconnected) return connect();
    // Starting again replaces the running session in the service.
    needsReconnect = false;
    // Switching from Proxy to VPN mode needs the VPN permission.
    if (!await VpnChannel.prepare(vpn: !proxyMode)) {
      error = 'VPN permission denied';
      notifyListeners();
      return;
    }
    try {
      await _start();
    } catch (e) {
      error = e is StateError ? e.message : '$e';
      notifyListeners();
    }
  }

  /// Live ping samples of the Realtime subscription (link → ms / when), so a double
  /// tap on connect doesn't pay for a second full sweep.
  final Map<String, ({int ms, int at})> _realtimePingCache = {};

  /// The Location menu's countries for the subscription types (their servers'
  /// own locations) and for Psiphon (its live regions) — only options that
  /// actually work; empty until the first computation, which shows the full menu.
  Set<String> _subRegions = {};
  Set<String> _psiphonRegions = {};

  /// The subscription-based types, whose Location list comes from the pool.
  static const _subModes = {
    ConnectionMode.realtime,
    ConnectionMode.dnsPath,
    ConnectionMode.premium,
    ConnectionMode.instant,
    ConnectionMode.auto,
    ConnectionMode.free,
  };

  /// The Location menu's countries: the subscription's own server countries for
  /// the subscription types, Psiphon's live server regions when Psiphon is the
  /// exit (or Auto's fallback), and the full menu otherwise. Offering a country
  /// that can't work is what made every pick look like it "landed in Germany".
  Set<String> get locationOptions {
    if (_subModes.contains(mode) && _subRegions.isNotEmpty) return _subRegions;
    if ((mode == ConnectionMode.psiphon || exitNode == ExitNode.psiphon) &&
        _psiphonRegions.isNotEmpty) {
      return _psiphonRegions;
    }
    return exitRegions.keys.toSet();
  }

  /// The distinct menu countries of [links]' servers — recomputed whenever the
  /// link list changes (init and every successful fetch).
  Future<void> _refreshSubRegions(List<String> links) async {
    try {
      await GeoCountry.ensureLoaded();
    } catch (_) {
      return;
    }
    final hosts = <String>{};
    for (final link in links) {
      final host = Subscription.endpointOf(link)?.$1;
      if (host != null) hosts.add(host);
    }
    final menu = {
      for (final c in GeoCountry.countriesOf(hosts))
        if (exitRegions.containsKey(c)) c,
    };
    if (!setEquals(menu, _subRegions)) {
      _subRegions = menu;
      if (!_disposed) notifyListeners();
    }
  }

  /// Psiphon's live regions (the remote list the core itself downloads), cached
  /// for a week; [PsiphonRegions.fallback] until a fetch lands.
  Future<void> _refreshPsiphonRegions() async {
    Set<String>? live;
    try {
      final cached = _prefs.getString('psiphon.regions');
      final at = _prefs.getInt('psiphon.regionsAt') ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (cached != null &&
          now - at < const Duration(days: 7).inMilliseconds) {
        live = (jsonDecode(cached) as List).whereType<String>().toSet();
      } else {
        live = await PsiphonRegions.fetch();
        if (live.isNotEmpty) {
          await _prefs.setString('psiphon.regions', jsonEncode(live.toList()));
          await _prefs.setInt('psiphon.regionsAt', now);
        }
      }
    } catch (_) {
      // Keep whatever we had (or the fallback below).
    }
    final source = live != null && live.isNotEmpty
        ? live
        : PsiphonRegions.fallback;
    final menu = {
      for (final c in source)
        if (exitRegions.containsKey(c)) c,
    };
    if (!setEquals(menu, _psiphonRegions)) {
      _psiphonRegions = menu;
      if (!_disposed) notifyListeners();
    }
  }

  /// Realtime subscription: re-fetch the link list when it's older than refreshSeconds
  /// (a failed fetch falls back to the cached servers), then ping every server live and
  /// store the fastest as the link the build dials — this runs before EVERY connect.
  /// The subscription's links: fetched when older than refreshSeconds (a failed
  /// fetch falls back to the cached list; an empty cache throws).
  Future<List<String>> _subscriptionLinks() async {
    final rt = profile.realtime;
    final url = rt.url.trim();
    if (url.isEmpty) {
      throw StateError('Set the subscription URL in Settings first.');
    }
    var links = rt.links;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (links.isEmpty || now - rt.fetchedAt > rt.refreshSeconds * 1000) {
      try {
        final fresh = await Subscription.fetch(url);
        links = fresh;
        _realtimePingCache.clear();
        write('realtime.links', fresh);
        write('realtime.fetchedAt', now);
        unawaited(_refreshSubRegions(fresh));
      } catch (e) {
        if (links.isEmpty) {
          throw StateError('Subscription refresh failed: $e');
        }
        // Offline: the cached servers still connect; the next connect refreshes.
      }
    }
    if (links.isEmpty) {
      throw StateError('The subscription has no usable servers.');
    }
    return links;
  }

  /// Realtime / DNS Path / Premium / Auto: fetch, then ping down to the pick.
  /// When not a single server answers the sweep the connect fails here: a dead
  /// pick must never reach the tunnel, where it would sit on "Connecting" while
  /// the service retries a server that was dead from the start.
  Future<void> _prepareRealtime() async {
    final links = await _subscriptionLinks();
    final best = await _fastestRealtime(links);
    if (best == null) {
      throw StateError(
        'No subscription server answered the ping. Check your connection and try again.',
      );
    }
    if (best != profile.realtime.selected) {
      write('realtime.selected', best);
    }
  }

  /// Instant: the same fetch, but no ping sweep on the connect path — the cached
  /// pick (inside the chosen Location's country) goes out while the ranking
  /// refreshes in the background for the next connect and Premium's pool.
  Future<void> _prepareInstant() async {
    final links = await _subscriptionLinks();
    final candidates = await _aliveCandidates(links);
    var pick = profile.realtime.selected;
    if (!candidates.contains(pick)) pick = candidates.first;
    if (pick != profile.realtime.selected) {
      write('realtime.selected', pick);
    }
    unawaited(_fastestRealtime(candidates));
  }

  /// Free: the pool baked into the app — no URL, no fetch — ranked like any list.
  Future<void> _prepareFree() async {
    if (builtinPool.isEmpty) {
      throw StateError('The built-in server pool is empty.');
    }
    final best = await _fastestRealtime(builtinPool);
    if (best == null) {
      throw StateError(
        'No built-in server answered the ping. Check your connection and try again.',
      );
    }
    if (best != profile.realtime.selected) {
      write('realtime.selected', best);
    }
  }

  /// [links] limited to the chosen Location's country — so the pick (and the
  /// my-IP check) actually lands where the user asked. When the country has no
  /// server in the pool, the full list still connects.
  Future<List<String>> _inExitRegion(List<String> links) async {
    final region = device.exitRegion;
    if (region.isEmpty) return links;
    try {
      await GeoCountry.ensureLoaded();
    } catch (_) {
      return links;
    }
    final filtered = <String>[];
    for (final link in links) {
      final host = Subscription.endpointOf(link)?.$1;
      if (host != null && GeoCountry.of(host) == region) filtered.add(link);
    }
    return filtered.isEmpty ? links : filtered;
  }

  /// [links] minus this session's failed picks: servers that pinged fine but
  /// never came up in the tunnel are dropped until the pool would empty (then
  /// the blacklist clears rather than bricking the connect).
  List<String> _sessionAlive(List<String> links) {
    if (_pickBlacklist.isEmpty) return links;
    final kept = [
      for (final l in links)
        if (!_pickBlacklist.contains(l)) l,
    ];
    if (kept.isEmpty) _pickBlacklist.clear();
    return kept.isEmpty ? links : kept;
  }

  /// [links] limited to the chosen Location's country, then minus this
  /// session's failed picks.
  Future<List<String>> _aliveCandidates(List<String> links) async =>
      _sessionAlive(await _inExitRegion(links));

  /// The pick for [links]: the fastest of the Location's slice of the pool,
  /// falling back to the whole pool when that slice is dead — a picked Location
  /// must still connect (filter first, fallback second, like Psiphon). Null only
  /// when not a single server in the whole pool answers.
  Future<String?> _fastestRealtime(List<String> links) async {
    final candidates = await _aliveCandidates(links);
    final best = await _fastestAmong(candidates);
    if (best != null || device.exitRegion.isEmpty) return best;
    // The chosen Location's own servers are all dead (its slice of the pool
    // answered nothing): fall back to the rest of the pool so a picked
    // Location still connects — filter first, fallback second, like Psiphon.
    final full = _sessionAlive(links);
    if (listEquals(full, candidates)) return best;
    return _fastestAmong(full);
  }

  /// The fastest of [candidates]: samples younger than 15 s are reused, the rest are
  /// pinged live; the top eight become `realtime.ranked` (Premium's pool and the
  /// path-guard's targets) - dead servers drop out of every list. Null when not
  /// a single server answers (after one immediate re-sweep): the caller fails
  /// the connect instead of dialing a server that didn't respond.
  Future<String?> _fastestAmong(List<String> candidates) async {
    var now = DateTime.now().millisecondsSinceEpoch;
    const ttl = 15000;
    final fresh = <String, int>{};
    final stale = <String>[];
    for (final link in candidates) {
      final sample = _realtimePingCache[link];
      if (sample != null && now - sample.at < ttl) {
        fresh[link] = sample.ms;
      } else {
        stale.add(link);
      }
    }
    if (stale.isNotEmpty) {
      final pinged = await Subscription.pingAll(stale);
      pinged.forEach(
        (link, ms) => _realtimePingCache[link] = (ms: ms, at: now),
      );
      fresh.addAll(pinged);
    }
    if (fresh.isEmpty && stale.isNotEmpty) {
      // Nothing answered - a blip, or the whole list went dark. One more sweep
      // before giving up, so a momentary hiccup doesn't fail the connect.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      now = DateTime.now().millisecondsSinceEpoch;
      final again = await Subscription.pingAll(stale);
      again.forEach(
        (link, ms) => _realtimePingCache[link] = (ms: ms, at: now),
      );
      fresh.addAll(again);
    }
    final alive = {for (final l in candidates) if (fresh.containsKey(l)) l};
    _realtimePingCache.removeWhere((link, _) => !alive.contains(link));
    if (alive.isEmpty) return null;
    final ranked = [
      for (final e in (fresh.entries.toList()
            ..sort((a, b) => a.value.compareTo(b.value)))
          .take(8))
        e.key,
    ];
    if (!listEquals(ranked, profile.realtime.ranked)) {
      write('realtime.ranked', ranked);
    }
    return ranked.first;
  }

  /// Single-pick subscription servers that failed the connection check this
  /// session: dropped from every candidate list until the pool would empty.
  final _pickBlacklist = <String>{};

  /// A message a stop must carry to the UI (native events keep clearing
  /// [error] with their own, usually empty, value).
  String? _pendingError;

  Timer? _pickWatchdog;
  var _pickFails = 0;

  /// The types that dial exactly one prepared server (no balancer watching it):
  /// a pick that hasn't come up within [pickGrace] is dead - blacklist it and
  /// reconnect onto the next ping-alive server.
  static const _singlePickModes = {
    ConnectionMode.realtime,
    ConnectionMode.dnsPath,
  };

  /// How long a single pick has to pass the connection check. Static (not
  /// final) so tests can shorten it, like [Subscription.pinger].
  static Duration pickGrace = const Duration(seconds: 20);

  static const _pickMaxFails = 3;

  void _armPickWatchdog() {
    _pickWatchdog?.cancel();
    _pickWatchdog = Timer(pickGrace, () async {
      _pickWatchdog = null;
      if (status != VpnStatus.connecting) return;
      final dead = profile.realtime.selected.trim();
      if (dead.isEmpty) return;
      _pickBlacklist.add(dead);
      if (++_pickFails >= _pickMaxFails) {
        _pendingError =
            'The subscription servers failed the connection check. '
            'Try again, or pick another Location.';
        await VpnChannel.stop();
        status = VpnStatus.disconnected;
        error = _pendingError;
        notifyListeners();
        return;
      }
      await reconnect();
    });
  }

  Timer? _workerWatchdog;
  var _workerTries = 0;

  /// The variants a stuck Worker connect cycles through: the native connection
  /// check has to pass within [workerGrace], or the next variant of the same
  /// worker gets its turn — Normal → Fragment → Browser Dialer — before the
  /// service's own give-up message lands. Static so tests can shorten it,
  /// like [pickGrace].
  static Duration workerGrace = const Duration(seconds: 35);

  static const _workerVariantOrder = [
    ConnectionVariant.normal,
    ConnectionVariant.fragment,
    ConnectionVariant.browserDialer,
  ];

  void _armWorkerWatchdog() {
    _workerWatchdog?.cancel();
    _workerWatchdog = Timer(workerGrace, () async {
      _workerWatchdog = null;
      if (status != VpnStatus.connecting) return;
      if (_workerTries >= _workerVariantOrder.length - 1) {
        // Every variant had its turn; the service's connection check gives up
        // on its own and reports why — don't shadow it with a second error.
        return;
      }
      _workerTries++;
      final current = _workerVariantOrder.indexOf(variant);
      setVariant(
        _workerVariantOrder[(current + 1) % _workerVariantOrder.length],
      );
      await reconnect();
    });
  }

  Future<void> _start() async {
    // Auto tries the subscription first; when it can't be reached at all it falls
    // back to Psiphon, which connects from anywhere with no configuration. The
    // other subscription types prepare their own pick before the build.
    var startMode = mode;
    switch (mode) {
      case ConnectionMode.realtime ||
          ConnectionMode.dnsPath ||
          ConnectionMode.premium:
        await _prepareRealtime();
      case ConnectionMode.auto:
        try {
          await _prepareRealtime();
        } catch (_) {
          startMode = ConnectionMode.psiphon;
        }
      case ConnectionMode.instant:
        await _prepareInstant();
      case ConnectionMode.free:
        await _prepareFree();
      default:
        break;
    }
    final build = await builder.build(startMode, variant: variant);
    // The Psiphon / Tor types connect directly. As an exit, Psiphon / Tor run only when the
    // config has their upstream inbound.
    final exitType = switch (startMode) {
      ConnectionMode.psiphon => ExitNode.psiphon,
      ConnectionMode.tor => ExitNode.tor,
      _ => null,
    };
    final inbounds = (build.config['inbounds'] as List?) ?? const [];
    bool hasInbound(String tag) =>
        inbounds.any((i) => i is Map && i['tag'] == tag);
    final dnsMode =
        startMode == ConnectionMode.serverless &&
        serverlessMode == ServerlessMode.dns;
    // SSH is the connection; a selected Tor / Psiphon exit runs through its Xray inbound.
    final exit = dnsMode
        ? null
        : exitType?.name ??
              const [
                'psiphon',
                'tor',
              ].where((name) => hasInbound('$name-in')).firstOrNull;
    // The Psiphon / Tor types are already named after their exit.
    final exitInRemark = exit != null && exitType == null;
    final config = {
      ...build.config,
      'bpbProbeOutboundTag': build.probeOutboundTag,
    };
    await VpnChannel.start(
      config: config,
      // Shown after the app name in the notification header: "BPB · Fragment · Psiphon".
      remark: [
        startMode.label,
        if (exitInRemark)
          XrayConfigBuilder.exitLabel(ExitNode.values.byName(exit)),
        if (proxyMode) 'Proxy',
      ].join(' · '),
      perAppMode: device.perAppMode.name,
      apps: device.perAppApps,
      mtu: device.mtu,
      appendHttpProxy: device.appendHttpProxy,
      proxyOnly: proxyMode,
      exit: exit,
      exitDirect: exitType != null,
      exitRegion: dnsMode ? '' : device.exitRegion,
      torBridge: startMode == ConnectionMode.tor ? device.torBridge : null,
      torCustomBridges: profile.tor.bridges,
      psiphonConfig: exit == 'psiphon'
          ? XrayConfigBuilder.psiphonConfigFor(startMode, device)
          : null,
      sshConfig: startMode == ConnectionMode.ssh
          ? jsonEncode(profile.ssh.toJson())
          : null,
      singboxConfig:
          startMode == ConnectionMode.tuic ||
          startMode == ConnectionMode.anytls
          ? jsonEncode(singboxConfigFor(startMode, profile))
          : null,
      browserDialer:
          startMode == ConnectionMode.worker &&
          variant == ConnectionVariant.browserDialer,
      verifyConnection: startMode.verifiesConnection,
    );
    // The pick above is part of this session now; don't offer a stale "reconnect".
    needsReconnect = false;
    startModeForGuard = startMode;
    if (_singlePickModes.contains(startMode)) {
      _armPickWatchdog();
    } else {
      _pickWatchdog?.cancel();
      _pickWatchdog = null;
    }
    if (startMode == ConnectionMode.worker) {
      _armWorkerWatchdog();
    } else {
      _workerWatchdog?.cancel();
      _workerWatchdog = null;
    }
  }

  bool renewingWarp = false;

  /// Registers a fresh WARP account.
  Future<void> renewWarpAccount() async {
    if (renewingWarp) return;
    renewingWarp = true;
    notifyListeners();
    try {
      final reg = await const WarpRegistrar().register();
      write('warp.account', reg.account.toJson());
      // Its endpoints: the v4 / v6 addresses Cloudflare offered, on each port (Best Ping picks).
      write('warp.endpoints', reg.endpoints);
    } on WarpException catch (e) {
      throw e.network ? NetworkStateError(e.message) : StateError(e.message);
    } finally {
      renewingWarp = false;
      notifyListeners();
    }
  }

  bool renewingMasque = false;

  /// Registers a fresh WARP account enrolled for MASQUE, like [renewWarpAccount].
  Future<void> renewMasqueAccount() async {
    if (renewingMasque) return;
    renewingMasque = true;
    notifyListeners();
    try {
      final reg = await const MasqueRegistrar().register();
      write('masque.account', reg.account.toJson());
      write('masque.endpoints', reg.endpoints);
    } on MasqueException catch (e) {
      throw e.network ? NetworkStateError(e.message) : StateError(e.message);
    } finally {
      renewingMasque = false;
      notifyListeners();
    }
  }

  /// Checks GitHub for a newer release: through the tunnel when connected (release downloads
  /// may be slow or blocked otherwise). Null when this is the latest.
  Future<AppUpdate?> checkForUpdate() async {
    final info = await VpnChannel.appInfo();
    final client = proxiedClient(isConnected ? LocalProxy.port : null);
    try {
      return await UpdateChecker(client)
          .check(installed: info.version, abis: info.abis);
    } on UpdateException catch (e) {
      throw StateError(e.message);
    } finally {
      client.close();
    }
  }

  /// Replaces Xray's geo files with the latest Iran-v2ray-rules release's, through the tunnel
  /// when connected (like [checkForUpdate]). A running connection uses them once it reconnects.
  Future<void> updateGeoAssets() async {
    final client = proxiedClient(isConnected ? LocalProxy.port : null);
    try {
      await VpnChannel.saveGeoAssets(
        await GeoAssetsDownloader(client).download(),
      );
    } on GeoAssetsException catch (e) {
      throw StateError(e.message);
    } on PlatformException catch (e) {
      throw StateError(e.message ?? "Couldn't save the geo assets");
    } finally {
      client.close();
    }
  }

  /// Gets bridges of [transports] from Tor Project (Moat). Goes through the tunnel when
  /// connected, since bridges.torproject.org is often filtered.
  Future<List<String>> fetchTorBridges(List<String> transports) async {
    try {
      return await TorBridgeFetcher(
        proxyPort: isConnected ? LocalProxy.port : null,
      ).fetch(transports);
    } on TorBridgesException catch (e) {
      throw StateError(
        isConnected
            ? e.message
            : '${e.message}. Connect first, then try again.',
      );
    }
  }

  /// Adds [lines] to the custom bridges, skipping ones already there; returns how many were added.
  int installTorBridges(List<String> lines) {
    final current = profile.tor.bridges;
    final added = lines.where((l) => !current.contains(l)).toSet().toList();
    if (added.isNotEmpty) write('tor.bridges', [...current, ...added]);
    return added.length;
  }

  /// Adds scan results to the selected protocol's existing endpoint setting.
  int installScannedIPs(List<String> ips, {required String protocol, required int port}) {
    final path = switch (protocol) {
      'vless' => 'vless.cleanIps',
      'warp' => 'warp.endpoints',
      'masque' => 'masque.endpoints',
      _ => throw ArgumentError.value(protocol, 'protocol'),
    };
    final current = readList(path);
    final values = ips.map((ip) {
      if (protocol == 'vless') return ip;
      return ip.contains(':') ? '[$ip]:$port' : '$ip:$port';
    });
    final added = values.where((value) => !current.contains(value)).toSet().toList();
    if (added.isNotEmpty) write(path, [...current, ...added]);
    return added.length;
  }

  Future<void> testPing() async {
    if (!isConnected || pinging) return;
    pinging = true;
    notifyListeners();
    try {
      pingMs = await VpnChannel.measureDelay();
      if (pingMs != null && pingMs! > 0) modeLatency[mode] = pingMs!;
    } catch (_) {
      pingMs = -1;
    }
    pinging = false;
    notifyListeners();
  }

  /// One tap: the fastest path — the best-measured available type, with no pinned exit
  /// or region — then connect (or switch the running session to it).
  Future<void> connectFastest() async {
    if (isBusy) return;
    final candidates = [
      for (final m in availableModes)
        if ((modeLatency[m] ?? -1) > 0) m,
    ]..sort((a, b) => modeLatency[a]!.compareTo(modeLatency[b]!));
    final target = candidates.isNotEmpty ? candidates.first : mode;
    if (target != mode) setMode(target);
    // The fastest path never pins an exit: default engine, any region.
    if (target != ConnectionMode.psiphon && target != ConnectionMode.tor) {
      setExitNode(ExitNode.worker);
    }
    setExitRegion('');
    if (status == VpnStatus.disconnected) {
      await connect();
    } else {
      await reconnect();
    }
  }

  /// Looks up the exit IPs (tunnel when connected, local ISP when disconnected).
  Future<void> refreshMyIps() async {
    if (loadingIps) return;
    loadingIps = true;
    notifyListeners();
    try {
      myIps = await fetchMyIps(connected: isConnected);
    } finally {
      loadingIps = false;
      notifyListeners();
    }
  }

  /// The LAN and local ISP address can change (Wi-Fi switch, hotspot on/off), so it's re-checked often.
  Future<void> refreshLocalIps() async {
    final ip = await lanIPv4();
    if (ip != lanIp) {
      lanIp = ip;
      notifyListeners();
      if (!isConnected) unawaited(refreshMyIps()); // Refresh local IP on network change
    }
  }

  // endregion

  // region Cloudflare API access

  /// Runs [action] with the API (routing and fallbacks are [CloudflareClient]'s).
  Future<T> _withApi<T>(
    String token,
    Future<T> Function(CloudflareApi api) action,
  ) async {
    final api = CloudflareApi(token);
    try {
      return await action(api);
    } finally {
      api.close();
    }
  }

  /// [_withApi], with Cloudflare's errors as [StateError]s for the UI.
  Future<T> _cf<T>(
    String token,
    Future<T> Function(CloudflareApi api) action,
  ) async {
    try {
      return await _withApi(token, action);
    } on CloudflareException catch (e) {
      throw StateError(e.message);
    }
  }

  // endregion

  // region deployments

  final _deploying = <String>{};
  final _deployAgain = <String>{};

  /// Why a deployment's last redeploy failed, by [deploymentKey].
  final deployErrors = <String, String>{};

  bool isDeploying(SavedCfAccount a, Deployment d) =>
      _deploying.contains(deploymentKey(a, d));

  /// A newer worker script than [d]'s is bundled.
  static bool updateAvailable(Deployment d) =>
      d.version < CloudflareApi.workerVersion;

  ({SavedCfAccount account, Deployment deployment})? _find(
    String accountId,
    WorkerType type,
  ) {
    final a = cfAccounts.where((a) => a.id == accountId).firstOrNull;
    final d = a?.deployment(type);
    return a == null || d == null ? null : (account: a, deployment: d);
  }

  /// Replaces [d] (by type) in [account] and saves.
  void _putDeployment(SavedCfAccount account, Deployment d) {
    final current = cfAccounts.where((a) => a.id == account.id).firstOrNull;
    if (current == null) return;
    unawaited(
      _saveAccounts([
        for (final a in cfAccounts)
          a.id == account.id ? current.withDeployment(d) : a,
      ]),
    );
  }

  /// Deploys the bundled script with the deployment's current ENV (also the script update).
  /// One at a time per deployment: a change while one runs deploys again after it.
  Future<void> redeploy(SavedCfAccount account, WorkerType type) async {
    final key = '${account.id}/${type.name}';
    if (!_deploying.add(key)) {
      _deployAgain.add(key);
      return;
    }
    deployErrors.remove(key);
    notifyListeners();
    try {
      do {
        _deployAgain.remove(key);
        final e = _find(account.id, type);
        if (e == null) break;
        final d = e.deployment;
        final env = CloudflareApi.encodeEnv(
          uuid: e.account.uuid,
          proxyIps: d.vless.proxyIps,
          fallbackUrl: d.vless.fallbackUrl ?? '',
        );
        final host = await _withApi(
          e.account.token,
          (api) => type == WorkerType.pages
              ? api.deployPages(e.account.id, d.name, env, create: false)
              : api.deployWorker(e.account.id, d.name, env),
        );
        final now = _find(account.id, type);
        if (now != null) {
          _putDeployment(
            now.account,
            now.deployment.copyWith(
              host: host,
              version: CloudflareApi.workerVersion,
              pending: _deployAgain.contains(key),
            ),
          );
        }
      } while (_deployAgain.contains(key));
    } catch (e) {
      _deployAgain.remove(key);
      deployErrors[key] = e is CloudflareException
          ? e.message
          : isNetworkError(e)
          ? "Can't reach Cloudflare."
          : '$e';
    } finally {
      _deploying.remove(key);
      notifyListeners();
    }
  }

  /// Redeploys what's due: changes that didn't deploy, and scripts older than
  /// [CloudflareApi.minWorkerVersion] (e.g. the app installed again after a long while).
  void _redeployDue() {
    for (final e in deployments) {
      final d = e.deployment;
      if (d.pending || d.version < CloudflareApi.minWorkerVersion) {
        unawaited(redeploy(e.account, d.type));
      }
    }
  }

  // endregion

  // region usage

  /// Refreshes the 24-hour Workers request usage for the selected deployment's account.
  Future<void> refreshUsage() async {
    final s = selected, w = worker;
    if (s == null || w == null || loadingUsage) return;
    loadingUsage = true;
    usageError = null;
    notifyListeners();
    try {
      // Pages Functions are reported under the project name, like Workers scripts.
      usage = await _withApi(
        s.account.token,
        (api) => api.workerUsage(w.accountId, w.name),
      );
    } catch (e) {
      usageError = e is CloudflareException
          ? e.message
          : 'Could not load usage';
    } finally {
      loadingUsage = false;
      notifyListeners();
    }
  }

  // endregion

  // region worker

  /// Waits for the selected deployment to come online: a WebSocket handshake, as a VPN client
  /// would start one. New workers.dev / pages.dev hosts take a little while to go live.
  /// Returns false if it's still unreachable (~2 minutes).
  Future<bool> waitForWorkerOnline() async {
    final w = worker;
    if (w == null) return false;
    for (var i = 0; i < 40; i++) {
      try {
        final socket = await WebSocket.connect('wss://${w.host}/')
            .timeout(const Duration(seconds: 10));
        await socket.close();
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
    return false;
  }

  ({SavedCfAccount account, Deployment deployment}) _manageable() =>
      selected ??
      (throw StateError('No VPN worker yet. Add a Cloudflare account first.'));

  /// Routes [hostname] to the selected deployment in Cloudflare (replacing its previous one).
  Future<void> setCustomDomain(String hostname) async {
    final s = _manageable();
    final w = worker!;
    if (hostname == w.customDomain) return;
    await _cf(s.account.token, (api) async {
      if (w.customDomain != null) {
        await api.detachCustomDomain(w, w.customDomain!);
      }
      await api.attachCustomDomain(w, hostname);
    });
    _putDeployment(
      s.account,
      s.deployment.copyWith(customDomain: () => hostname),
    );
    _markChangedWhileConnected();
  }

  /// Detaches the selected deployment's custom domain in Cloudflare.
  Future<void> removeCustomDomain() async {
    final s = _manageable();
    final w = worker!;
    final domain = w.customDomain;
    if (domain == null) return;
    await _cf(s.account.token, (api) => api.detachCustomDomain(w, domain));
    _putDeployment(s.account, s.deployment.copyWith(customDomain: () => null));
    _markChangedWhileConnected();
  }

  // endregion

  // region Cloudflare accounts

  Future<void> _saveAccounts(List<SavedCfAccount> accounts) async {
    cfAccounts = accounts;
    _profile = null;
    notifyListeners();
    await _secrets.write(
      key: _kSecretAccounts,
      value: jsonEncode(cfAccounts.map((a) => a.toJson()).toList()),
    );
  }

  /// Checks [token]; returns it cleaned up, its user's email and the accounts it can access.
  Future<({String token, String email, List<CfAccount> accounts})> checkCfToken(
    String token,
  ) async {
    final CloudflareApi api;
    try {
      api = CloudflareApi(token);
    } on CloudflareException catch (e) {
      throw StateError(e.message);
    }
    try {
      final accounts = await api.accounts();
      if (accounts.isEmpty) {
        throw StateError('This token has no account access');
      }
      return (
        token: api.token,
        email: await api.userEmail(),
        accounts: accounts,
      );
    } on CloudflareException catch (e) {
      throw StateError(e.message);
    } finally {
      api.close();
    }
  }

  /// Deploys a fresh [type] worker in [accountId] with [uuid] in its ENV; nothing is saved (see
  /// [addCfAccount]). Through Network failures throw [NetworkStateError].
  Future<Deployment> deployFresh({
    required String token,
    required String accountId,
    required WorkerType type,
    required String uuid,
  }) async {
    final env = CloudflareApi.encodeEnv(
      uuid: uuid,
      proxyIps: const [],
      fallbackUrl: '',
    );
    final api = CloudflareApi(token);
    try {
      final name = await api.freeName(accountId, type);
      final host = type == WorkerType.pages
          ? await api.deployPages(accountId, name, env, create: true)
          : await api.deployWorker(accountId, name, env);
      return Deployment(
        type: type,
        name: name,
        host: host,
        version: CloudflareApi.workerVersion,
      );
    } on CloudflareException catch (e) {
      throw StateError(e.message);
    } catch (e) {
      if (isNetworkError(e)) {
        throw NetworkStateError("Can't reach Cloudflare: $e");
      }
      rethrow;
    } finally {
      api.close();
    }
  }

  /// Saves [account] once its Workers and Pages are both deployed, and selects it unless a usable
  /// deployment already is. Adding an account again replaces it: its earlier workers are deleted
  /// from Cloudflare (best effort).
  Future<void> addCfAccount({
    required String token,
    required String email,
    required CfAccount account,
    required String uuid,
    required List<Deployment> deployments,
  }) async {
    final earlier = cfAccounts.where((a) => a.id == account.id).firstOrNull;
    if (earlier != null) {
      await _deleteDeployments(earlier).catchError((_) {});
    }
    final saved = SavedCfAccount(
      id: account.id,
      name: account.name,
      token: token,
      email: email,
      uuid: uuid,
      deployments: [...deployments]
        ..sort((a, b) => a.type.index.compareTo(b.type.index)),
    );
    final wasUsable = selected != null && selected!.account.id != account.id;
    await _saveAccounts([
      ...cfAccounts.where((a) => a.id != account.id),
      saved,
    ]);
    if (!wasUsable) selectDeployment(saved, saved.deployments.first);
  }

  /// Deletes [deployments] of [accountId] from Cloudflare, custom domains first (see
  /// CloudflareApi.deleteDeployment). The setup wizard uses it for a half-deployed account it
  /// skips.
  Future<void> deleteFresh({
    required String token,
    required String accountId,
    required List<Deployment> deployments,
  }) async {
    final api = CloudflareApi(token);
    try {
      for (final d in deployments) {
        await api.deleteDeployment(
          ActiveWorker(
            accountId: accountId,
            name: d.name,
            type: d.type,
            host: d.host,
            customDomain: d.customDomain,
          ),
        );
      }
    } finally {
      api.close();
    }
  }

  Future<void> _deleteDeployments(SavedCfAccount account) =>
      _cf(account.token, (api) async {
        for (final d in account.deployments) {
          await api.deleteDeployment(
            ActiveWorker(
              accountId: account.id,
              name: d.name,
              type: d.type,
              host: d.host,
              customDomain: d.customDomain,
            ),
          );
        }
      });

  /// Removes the account: its custom domains and workers from Cloudflare, then the account from
  /// this device. With [cleanUp] false (Cloudflare couldn't be reached or refused), only the
  /// latter. Network failures throw [NetworkStateError].
  Future<void> removeCfAccount(
    SavedCfAccount account, {
    bool cleanUp = true,
  }) async {
    if (selected?.account.id == account.id &&
        status != VpnStatus.disconnected) {
      await disconnect();
    }
    if (cleanUp) {
      try {
        await _deleteDeployments(account);
      } on StateError {
        rethrow;
      } catch (e) {
        if (isNetworkError(e)) {
          throw NetworkStateError("Can't reach Cloudflare: $e");
        }
        rethrow;
      }
    }
    await _saveAccounts(cfAccounts.where((a) => a.id != account.id).toList());
  }

  // endregion
}

/// Makes [AppState] available to the widget tree.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Access without subscribing to rebuilds (for callbacks).
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
