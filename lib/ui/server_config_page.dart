import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../models/settings.dart';
import '../services/chain_proxy.dart';
import '../services/proxy_uri.dart';
import '../services/xray/models.dart';
import '../state/app_state.dart';
import 'prefs.dart';
import 'theme.dart';

/// Server settings for the direct server types (Shadowsocks, Trojan, Hysteria 2, VLESS
/// Reality, WireGuard): the fields of the type's profile section, plus a share-link import.
class ServerConfigPage extends StatefulWidget {
  const ServerConfigPage({super.key, required this.mode});

  final ConnectionMode mode;

  @override
  State<ServerConfigPage> createState() => _ServerConfigPageState();
}

/// One form field: `<section>.<key>` in the profile, read as text into a controller.
class _Field {
  /// The profile path key ("server", "port"…); the section comes from the mode.
  final String key;
  final String label;
  final String? helper;
  final bool secret;
  final bool required;
  final TextInputType? keyboard;
  final List<String>? options;
  final String? Function(String value)? validate;

  const _Field(
    this.key,
    this.label, {
    this.helper,
    this.secret = false,
    this.required = false,
    this.keyboard,
    this.options,
    this.validate,
  });
}

/// A boolean profile value shown as a switch.
class _Toggle {
  final String key;
  final String label;
  final String? subtitle;
  const _Toggle(this.key, this.label, [this.subtitle]);
}

/// The profile section of each type.
String _section(ConnectionMode mode) => switch (mode) {
  ConnectionMode.shadowsocks => 'shadowsocks',
  ConnectionMode.trojan => 'trojan',
  ConnectionMode.hysteria2 => 'hysteria2',
  ConnectionMode.reality => 'reality',
  ConnectionMode.wireguard => 'wireguard',
  ConnectionMode.xdrive => 'xdrive',
  ConnectionMode.tuic => 'tuic',
  ConnectionMode.anytls => 'anytls',
  ConnectionMode.realtime ||
  ConnectionMode.dnsPath ||
  ConnectionMode.auto ||
  ConnectionMode.premium ||
  ConnectionMode.instant ||
  ConnectionMode.free => 'realtime',
  _ => throw StateError('Not a direct server type: ${mode.name}'),
};

/// The TLS fingerprints the TLS types offer.
const _fingerprints = ['chrome', 'firefox', 'safari', 'edge', 'ios', 'android'];

/// The Shadowsocks ciphers the outbound offers (2022 first: the AEAD ones).
const _ssMethods = [
  '2022-blake3-aes-128-gcm',
  '2022-blake3-aes-256-gcm',
  '2022-blake3-chacha20-poly1305',
  'chacha20-ietf-poly1305',
  'aes-256-gcm',
  'aes-128-gcm',
  'xchacha20-ietf-poly1305',
];

List<_Field> _fields(ConnectionMode mode) => switch (mode) {
  ConnectionMode.shadowsocks => const [
    _Field('server', 'Server address', required: true),
    _Field(
      'port',
      'Port',
      required: true,
      keyboard: TextInputType.number,
      validate: _port,
    ),
    _Field('method', 'Encryption', options: _ssMethods),
    _Field('password', 'Password', secret: true, required: true),
  ],
  ConnectionMode.trojan => const [
    _Field('server', 'Server address', required: true),
    _Field(
      'port',
      'Port',
      required: true,
      keyboard: TextInputType.number,
      validate: _port,
    ),
    _Field('password', 'Password', secret: true, required: true),
    _Field(
      'sni',
      'SNI / server name',
      helper: 'Empty uses the server address.',
    ),
    _Field('tlsFingerprint', 'TLS fingerprint', options: _fingerprints),
  ],
  ConnectionMode.hysteria2 => const [
    _Field('server', 'Server address', required: true),
    _Field(
      'port',
      'Port',
      required: true,
      keyboard: TextInputType.number,
      validate: _port,
    ),
    _Field(
      'auth',
      'Auth password',
      secret: true,
      helper: 'Empty when the server needs none.',
    ),
    _Field(
      'sni',
      'SNI / server name',
      helper: 'Empty uses the server address.',
    ),
    _Field(
      'obfsPassword',
      'Salamander obfuscation',
      secret: true,
      helper: 'Obfuscation password; empty turns it off.',
    ),
    _Field(
      'portHopping',
      'Port hopping',
      helper: 'Range like 20000-50000; empty turns it off.',
    ),
  ],
  ConnectionMode.reality => const [
    _Field('server', 'Server address', required: true),
    _Field(
      'port',
      'Port',
      required: true,
      keyboard: TextInputType.number,
      validate: _port,
    ),
    _Field('uuid', 'UUID', secret: true, required: true),
    _Field(
      'sni',
      'Destination site (SNI)',
      required: true,
      helper: 'A real site in front of the server, e.g. www.example.com.',
    ),
    _Field('publicKey', 'REALITY public key (pbk)', secret: true, required: true),
    _Field('shortId', 'Short ID (sid)'),
    _Field('spiderX', 'Spider path (spx)'),
    _Field('fingerprint', 'TLS fingerprint', options: _fingerprints),
    _Field('transport', 'Transport', options: ['tcp', 'grpc', 'ws']),
    _Field('host', 'Transport host', helper: 'gRPC / WebSocket host header.'),
    _Field('path', 'Transport path / service name'),
    _Field('authority', 'gRPC authority'),
  ],
  ConnectionMode.wireguard => const [
    _Field('server', 'Endpoint host', required: true),
    _Field(
      'port',
      'Endpoint port',
      required: true,
      keyboard: TextInputType.number,
      validate: _port,
    ),
    _Field(
      'privateKey',
      'Private key',
      secret: true,
      required: true,
      validate: _nonSpace,
    ),
    _Field('publicKey', 'Peer public key', secret: true, required: true),
    _Field(
      'address',
      'Tunnel addresses',
      required: true,
      helper: 'Comma separated, e.g. 10.0.0.2/32, fd00::2/128.',
    ),
    _Field('presharedKey', 'Preshared key', secret: true),
    _Field(
      'allowedIps',
      'Allowed IPs',
      helper: 'Comma separated; 0.0.0.0/0, ::/0 routes everything.',
    ),
    _Field('dns', 'DNS servers', helper: 'Comma separated IPs.'),
    _Field(
      'mtu',
      'MTU',
      keyboard: TextInputType.number,
      validate: _port0,
      helper: '0 keeps the default.',
    ),
    _Field(
      'keepAlive',
      'Persistent keepalive (seconds)',
      keyboard: TextInputType.number,
      validate: _port0,
    ),
    _Field(
      'reserved',
      'Reserved bytes',
      helper: 'Three comma separated numbers, e.g. 1, 2, 3.',
    ),
  ],
  ConnectionMode.xdrive => const [
    _Field(
      'server',
      'Google front address',
      required: true,
      helper: 'A real Google IP or host the transport dials on 443.',
    ),
    _Field(
      'port',
      'Port',
      required: true,
      keyboard: TextInputType.number,
      validate: _port,
    ),
    _Field('uuid', 'UUID', secret: true, required: true),
    _Field(
      'encryption',
      'VLESS encryption',
      secret: true,
      required: true,
      helper: 'Client half of `xray vlessenc`; the server holds decryption.',
    ),
    _Field(
      'folder',
      'Drive folder ID',
      required: true,
      helper: 'The folder both ends share.',
    ),
    _Field('clientId', 'OAuth client ID', secret: true, required: true),
    _Field('clientSecret', 'OAuth client secret', secret: true, required: true),
    _Field('refreshToken', 'OAuth refresh token', secret: true, required: true),
    _Field('sni', 'TLS SNI', helper: 'Defaults to www.google.com.'),
    _Field('network', 'Carrier', options: ['h2', 'h3']),
  ],
  ConnectionMode.tuic => const [
    _Field('server', 'Server address', required: true),
    _Field(
      'port',
      'Port',
      required: true,
      keyboard: TextInputType.number,
      validate: _port,
    ),
    _Field('uuid', 'UUID', secret: true, required: true),
    _Field('password', 'Password', secret: true, required: true),
    _Field(
      'sni',
      'SNI / server name',
      helper: 'Empty uses the server address.',
    ),
    _Field(
      'congestion',
      'Congestion control',
      options: ['bbr', 'cubic', 'newreno'],
    ),
    _Field(
      'udpRelayMode',
      'UDP relay mode',
      options: ['native', 'quic'],
    ),
  ],
  ConnectionMode.anytls => const [
    _Field('server', 'Server address', required: true),
    _Field(
      'port',
      'Port',
      required: true,
      keyboard: TextInputType.number,
      validate: _port,
    ),
    _Field('password', 'Password', secret: true, required: true),
    _Field(
      'sni',
      'SNI / server name',
      helper: 'Empty uses the server address.',
    ),
  ],
  ConnectionMode.realtime ||
  ConnectionMode.dnsPath ||
  ConnectionMode.auto ||
  ConnectionMode.premium ||
  ConnectionMode.instant ||
  ConnectionMode.free => const [
    _Field(
      'url',
      'Subscription URL',
      required: true,
      helper: 'A base64 or plain list of share links; refreshed before every connect.',
    ),
    _Field(
      'refreshSeconds',
      'Refresh every (s)',
      keyboard: TextInputType.number,
      validate: _port,
      helper: 'Minimum seconds between live refreshes (default 30).',
    ),
  ],
  _ => const <_Field>[],
};

List<_Toggle> _toggles(ConnectionMode mode) => switch (mode) {
  ConnectionMode.trojan => const [
    _Toggle('allowInsecure', 'Accept any certificate', 'For self-signed servers.'),
  ],
  ConnectionMode.hysteria2 => const [
    _Toggle('allowInsecure', 'Accept any certificate', 'For self-signed servers.'),
  ],
  ConnectionMode.tuic => const [
    _Toggle('allowInsecure', 'Accept any certificate', 'For self-signed servers.'),
  ],
  ConnectionMode.anytls => const [
    _Toggle('allowInsecure', 'Accept any certificate', 'For self-signed servers.'),
  ],
  _ => const [],
};

String? _port(String? value) {
  final n = int.tryParse((value ?? '').trim());
  return n == null || n < 1 || n > 65535 ? 'Enter a port from 1 to 65535' : null;
}

String? _port0(String? value) {
  final n = int.tryParse((value ?? '').trim());
  return n == null || n < 0 || n > 65535 ? 'Enter a number from 0 to 65535' : null;
}

String? _nonSpace(String? value) =>
    (value ?? '').trim().isEmpty ? 'Required' : null;

class _ServerConfigPageState extends State<ServerConfigPage> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, bool> _switches = {};
  final _link = TextEditingController();
  String? _linkError;
  String? _linkDone;
  bool _dirty = false;
  final Set<String> _hidden = {};

  ConnectionMode get _mode => widget.mode;
  String get _sec => _section(_mode);

  @override
  void initState() {
    super.initState();
    final profile = AppScope.read(context).profile;
    final values = _profileValues(profile);
    for (final field in _fields(_mode)) {
      _controllers[field.key] = TextEditingController(
        text: '${values[field.key] ?? ''}',
      )..addListener(_updateDirty);
    }
    for (final toggle in _toggles(_mode)) {
      _switches[toggle.key] = values[toggle.key] == true;
    }
  }

  /// The profile's current field values for the type: text and switches, with lists
  /// (addresses, reserved bytes…) as comma separated text the form can edit.
  Map<String, Object?> _profileValues(Profile profile) {
    final json = switch (_mode) {
      ConnectionMode.shadowsocks => profile.shadowsocks.toJson(),
      ConnectionMode.trojan => profile.trojan.toJson(),
      ConnectionMode.hysteria2 => profile.hysteria2.toJson(),
      ConnectionMode.reality => profile.reality.toJson(),
      ConnectionMode.wireguard => profile.wireguard.toJson(),
      ConnectionMode.xdrive => profile.xdrive.toJson(),
      ConnectionMode.tuic => profile.tuic.toJson(),
      ConnectionMode.anytls => profile.anytls.toJson(),
      ConnectionMode.realtime ||
      ConnectionMode.dnsPath ||
      ConnectionMode.auto ||
      ConnectionMode.premium ||
      ConnectionMode.instant ||
      ConnectionMode.free => profile.realtime.toJson(),
      _ => <String, dynamic>{},
    };
    final out = <String, Object?>{};
    for (final e in json.entries) {
      final v = e.value;
      if (v is String || v is bool || v is num) {
        out[e.key] = v;
      } else if (v is List) {
        out[e.key] = v.join(', ');
      }
    }
    return out;
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _link.dispose();
    super.dispose();
  }

  void _updateDirty() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final state = AppScope.read(context);
    for (final field in _fields(_mode)) {
      final raw = _controllers[field.key]!.text.trim();
      final Object? value;
      if (raw.isEmpty || (field.key == 'flow' && raw == 'none')) {
        // Empty is "not set" (back to the default); "none" flow means no flow at all.
        value = null;
      } else if (field.keyboard == TextInputType.number) {
        value = int.tryParse(raw);
      } else if (field.key == 'address' ||
          field.key == 'allowedIps' ||
          field.key == 'dns') {
        value = _splitList(raw);
      } else if (field.key == 'reserved') {
        value = _splitInts(raw);
      } else {
        value = raw;
      }
      state.write('$_sec.${field.key}', value);
    }
    for (final toggle in _toggles(_mode)) {
      state.write('$_sec.${toggle.key}', _switches[toggle.key] == true);
    }
    if (mounted) setState(() => _dirty = false);
    Navigator.of(context).pop();
  }

  static List<String> _splitList(String raw) => [
    for (final part in raw.split(','))
      if (part.trim().isNotEmpty) part.trim(),
  ];

  static List<int> _splitInts(String raw) => [
    for (final part in raw.split(','))
      if (int.tryParse(part.trim()) case final n?) n,
  ];

  Future<void> _confirmLeave() async {
    final choice = await showDialog<_LeaveChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save changes?'),
        content: Text('You have unsaved ${widget.mode.label} settings.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(_LeaveChoice.cancel),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_LeaveChoice.discard),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_LeaveChoice.save),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case _LeaveChoice.save:
        _save();
        break;
      case _LeaveChoice.discard:
        setState(() => _dirty = false);
        Navigator.of(context).pop();
        break;
      case _LeaveChoice.cancel:
      case null:
        break;
    }
  }

  /// Fills the form from a share link of the type (`ss://`, `trojan://`, `hysteria2://`,
  /// `vless://…security=reality…`, `wireguard://` or a WireGuard config).
  void _import() {
    final text = _link.text.trim();
    if (text.isEmpty) return;
    try {
      final values = _parseLink(text);
      for (final entry in values.entries) {
        final controller = _controllers[entry.key];
        if (controller != null) controller.text = entry.value;
      }
      setState(() {
        _linkError = null;
        _linkDone = 'Link imported. Review and save.';
        _dirty = true;
      });
    } on FormatException catch (e) {
      setState(() {
        _linkError = e.message;
        _linkDone = null;
      });
    }
  }

  /// The link's fields as form values (controller keys).
  Map<String, String> _parseLink(String text) {
    String linkText;
    if (text.contains('[Interface]')) {
      if (_mode != ConnectionMode.wireguard) {
        throw const FormatException('A WireGuard config is only for WireGuard.');
      }
      linkText = wireGuardConfToChain(text).link;
    } else {
      linkText = text;
    }
    final link = ProxyUri.parse(linkText);
    void need(String protocol) {
      if (link.protocol != protocol) {
        throw FormatException(
          'This is a ${link.protocol} link, not ${widget.mode.label}.',
        );
      }
    }

    switch (_mode) {
      case ConnectionMode.shadowsocks:
        need('shadowsocks');
        return {
          'server': link.server,
          'port': '${link.port}',
          'method': link['method'] ?? '',
          'password': link['password'] ?? '',
        };
      case ConnectionMode.trojan:
        need('trojan');
        return {
          'server': link.server,
          'port': '${link.port}',
          'password': link['password'] ?? '',
          'sni': link['sni'] ?? '',
          if (link['fp'] != null) 'tlsFingerprint': link['fp']!,
        };
      case ConnectionMode.hysteria2:
        need('hysteria2');
        return {
          'server': link.server,
          'port': '${link.port}',
          'auth': link['auth'] ?? '',
          'sni': link['sni'] ?? '',
          'obfsPassword': link['obfs-password'] ?? '',
          'portHopping': link['mport'] ?? '',
        };
      case ConnectionMode.reality:
        need('vless');
        if (link['security']?.toLowerCase() != 'reality') {
          throw const FormatException('This VLESS link does not use REALITY.');
        }
        final type = (link['type'] ?? 'tcp').toLowerCase();
        if (type != 'tcp' && type != 'grpc' && type != 'ws') {
          throw FormatException('Transport "$type" is not supported; use tcp, grpc or ws.');
        }
        final path = link['path'] ?? link['serviceName'] ?? '';
        return {
          'server': link.server,
          'port': '${link.port}',
          'uuid': link['uuid'] ?? '',
          'sni': link['sni'] ?? '',
          'publicKey': link['pbk'] ?? '',
          'shortId': link['sid'] ?? '',
          'spiderX': link['spx'] ?? '/',
          'flow': link['flow'] ?? 'xtls-rprx-vision',
          'fingerprint': link['fp'] ?? 'chrome',
          'transport': type,
          'host': link['host'] ?? '',
          'path': path,
          'authority': link['authority'] ?? '',
        };
      case ConnectionMode.wireguard:
        need('wireguard');
        final reserved = [
          for (final part in (link['reserved'] ?? '').split(','))
            if (int.tryParse(part.trim()) case final n?) n,
        ];
        return {
          'server': link.server,
          'port': '${link.port}',
          'privateKey': link['privateKey'] ?? '',
          'publicKey': link['publickey'] ?? '',
          'presharedKey': link['presharedkey'] ?? '',
          'address': link['address'] ?? '',
          'allowedIps': link['allowedips'] ?? '',
          'dns': link['dns'] ?? '',
          'mtu': link['mtu'] ?? '',
          'keepAlive': link['keepalive'] ?? '',
          if (reserved.length == 3) 'reserved': reserved.join(', '),
        };
      default:
        throw FormatException('${widget.mode.label} has no share links.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fields = _fields(_mode);
    final toggles = _toggles(_mode);
    // Reality's transport-only fields stay hidden on tcp.
    final transport = _controllers['transport']?.text;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && _dirty) await _confirmLeave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('${widget.mode.label} settings'),
          actions: [
            TextButton(onPressed: _save, child: const Text('Save')),
          ],
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              const SectionHeader('Server'),
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                shape: roundedShape(
                  kHeroRadius,
                  side: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.75),
                    width: 0.75,
                  ),
                ),
                elevation: 0,
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      for (final field in fields)
                        if (_visible(field, transport)) ...[
      if (field.options != null) ...[
        // The key rebuilds the dropdown after an import changes the controller; a stored
        // value outside the list (an exotic cipher) is added so it stays visible.
        Builder(
          builder: (context) {
            final text = _controllers[field.key]?.text ?? '';
            final options = [...field.options!];
            if (text.isNotEmpty && !options.contains(text)) options.add(text);
            return DropdownButtonFormField<String>(
              key: ValueKey('${field.key}:$text'),
              initialValue: options.contains(text) ? text : options.first,
              borderRadius: BorderRadius.circular(kMenuRadius),
              decoration: InputDecoration(
                labelText: field.label,
                helperText: field.helper,
                helperMaxLines: 2,
              ),
              items: [
                for (final option in options)
                  DropdownMenuItem(
                    value: option,
                    child: Text(option.isEmpty ? 'None' : option),
                  ),
              ],
              onChanged: (value) {
                _controllers[field.key]!.text = value ?? '';
                _updateDirty();
              },
            );
          },
        ),
      ] else
                            TextFormField(
                              controller: _controllers[field.key],
                              decoration: InputDecoration(
                                labelText: field.label,
                                helperText: field.helper,
                                helperMaxLines: 2,
                                suffixIcon: field.secret
                                    ? _visibilityButton(field.key)
                                    : null,
                              ),
                              obscureText:
                                  field.secret &&
                                  !_hidden.contains(field.key),
                              autocorrect: false,
                              keyboardType: field.keyboard,
                              validator: (value) {
                                if (field.required &&
                                    (value ?? '').trim().isEmpty) {
                                  return 'Required';
                                }
                                return field.validate?.call(value ?? '');
                              },
                            ),
                        ],
                      for (final toggle in toggles)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(toggle.label),
                          subtitle: toggle.subtitle == null
                              ? null
                              : Text(toggle.subtitle!),
                          value: _switches[toggle.key] ?? false,
                          onChanged: (v) =>
                              setState(() => _switches[toggle.key] = v),
                        ),
                    ],
                  ),
                ),
              ),
              if (_mode != ConnectionMode.realtime &&
                  _mode != ConnectionMode.dnsPath &&
                  _mode != ConnectionMode.auto &&
                  _mode != ConnectionMode.premium &&
                  _mode != ConnectionMode.instant &&
                  _mode != ConnectionMode.free) ...[
              const SizedBox(height: 16),
              const SectionHeader('Import'),
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                shape: roundedShape(kCardRadius),
                elevation: 0,
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      Text(
                        'Paste a ${_linkExample()} share link (or a WireGuard config) to fill the fields.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      TextField(
                        controller: _link,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'Share link',
                          errorText: _linkError,
                          suffixIcon: IconButton(
                            tooltip: 'Import',
                            icon: const Icon(Symbols.download_rounded),
                            onPressed: _import,
                          ),
                        ),
                        minLines: 1,
                        maxLines: 3,
                        onChanged: (_) {
                          if (_linkError != null || _linkDone != null) {
                            setState(() {
                              _linkError = null;
                              _linkDone = null;
                            });
                          }
                        },
                      ),
                      if (_linkDone != null)
                        Text(
                          _linkDone!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.primary,
                          ),
                        ),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FilledButton.tonalIcon(
                          onPressed: _import,
                          icon: const Icon(Symbols.download_rounded, size: 20),
                          label: const Text('Import link'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),              ],

            ],
          ),
        ),
      ),
    );
  }

  /// Whether the field shows on the current transport (Reality's grpc / ws fields).
  bool _visible(_Field field, String? transport) {
    if (_mode != ConnectionMode.reality) return true;
    final t = transport ?? 'tcp';
    return switch (field.key) {
      'host' => t == 'ws',
      'authority' => t == 'grpc',
      'path' => t == 'ws' || t == 'grpc',
      _ => true,
    };
  }

  String _linkExample() => switch (_mode) {
    ConnectionMode.shadowsocks => 'ss://',
    ConnectionMode.trojan => 'trojan://',
    ConnectionMode.hysteria2 => 'hysteria2://',
    ConnectionMode.reality => 'vless://…security=reality',
    ConnectionMode.wireguard => 'wireguard://',
    ConnectionMode.xdrive => 'vless://…transport=xdrive',
    _ => 'share',
  };

  /// The eye button of a hidden field.
  Widget _visibilityButton(String key) {
    final shown = _hidden.contains(key);
    return IconButton(
      tooltip: shown ? 'Hide' : 'Show',
      onPressed: () => setState(() => shown ? _hidden.remove(key) : _hidden.add(key)),
      icon: Icon(
        shown ? Symbols.visibility_off_rounded : Symbols.visibility_rounded,
      ),
    );
  }
}

enum _LeaveChoice { save, discard, cancel }
