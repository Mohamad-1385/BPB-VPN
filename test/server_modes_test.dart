import 'package:bpb/models/settings.dart';
import 'package:bpb/services/singbox/config.dart';
import 'package:bpb/services/xray/models.dart';
import 'package:bpb/services/xray/xray_config_builder.dart';
import 'package:flutter_test/flutter_test.dart';

/// The five direct server connection types: settings storage, Xray outbounds and privacy.
const worker = ActiveWorker(
  accountId: '0123456789abcdef0123456789abcdef',
  name: 'k3x9m2q7tz',
  type: WorkerType.workers,
  host: 'k3x9m2q7tz.example.workers.dev',
);
const uuid = '6f0c3d7e-1b2a-4c5d-8e9f-0a1b2c3d4e5f';

Future<List<String>> fakeResolve(String host, {required bool ipv6}) async =>
    const ['192.0.2.10'];

XrayConfigBuilder builder(Map<String, dynamic> profile) => XrayConfigBuilder(
  Profile.fromJson(profile),
  const DeviceSettings(),
  worker: worker,
  uuid: uuid,
  resolver: fakeResolve,
);

/// The outbound whose tag routing sends traffic through ("proxy"), as a map.
Map<String, dynamic> proxyOutbound(Map<String, dynamic> config) {
  final outbounds = (config['outbounds'] as List).whereType<Map<String, dynamic>>();
  return outbounds.firstWhere((o) => o['tag'] == 'proxy');
}

Map<String, dynamic> udpBlockRules(Map<String, dynamic> config) {
  final rules = (config['routing'] as Map)['rules'] as List;
  return rules
      .whereType<Map<String, dynamic>>()
      .firstWhere(
        (r) => r['network'] == 'udp' && r['outboundTag'] == 'block',
        orElse: () => <String, dynamic>{},
      );
}

void main() {
  test('direct server settings read sparsely and round-trip', () {
    const profile = Profile();
    expect(profile.shadowsocks.isConfigured, isFalse);
    expect(profile.trojan.isConfigured, isFalse);
    expect(profile.hysteria2.isConfigured, isFalse);
    expect(profile.reality.isConfigured, isFalse);
    expect(profile.wireguard.isConfigured, isFalse);

    final p = Profile.fromJson(const Profile().toJson())
        .updated('trojan.server', 'trojan.example.com')
        .updated('trojan.password', 'secret')
        .updated('reality.server', 'reality.example.com')
    .updated('reality.uuid', '11111111-2222-3333-4444-555555555555')
        .updated('reality.sni', 'www.example.com')
        .updated('reality.publicKey', 'pbk')
        .updated('hysteria2.server', 'hy.example.com');
    expect(p.trojan.isConfigured, isTrue);
    expect(p.reality.isConfigured, isTrue);
    expect(p.hysteria2.isConfigured, isTrue);
    expect(p.shadowsocks.isConfigured, isFalse);
    // Only what differs from the defaults is stored.
    final sparse = p.toSparseJson();
    expect(sparse.containsKey('wireguard'), isFalse);
    expect(sparse.containsKey('shadowsocks'), isFalse);
    expect(Profile.fromJson(sparse).toJson(), p.toJson());
  });

  test('server credentials never leave the device in exported files', () {
    final p = Profile.fromJson(const Profile().toJson())
        .updated('shadowsocks.server', 'ss.example.com')
        .updated('shadowsocks.password', 'top-secret')
        .updated('trojan.password', 'also-secret')
        .updated('wireguard.privateKey', 'private');
    final export = p.toExportJson();
    expect(export.containsKey('shadowsocks'), isFalse);
    expect(export.containsKey('trojan'), isFalse);
    expect(export.containsKey('hysteria2'), isFalse);
    expect(export.containsKey('reality'), isFalse);
    expect(export.containsKey('wireguard'), isFalse);
    expect(export.containsKey('xdrive'), isFalse);
    expect(p.keepingPrivate(Profile.fromJson(export)).trojan.password,
        'also-secret');
  });

  group('outbounds', () {
    test('Trojan dials its server over TLS with the SNI', () async {
      final build = await builder({
        'trojan': {
          'server': 'trojan.example.com',
          'port': 8443,
          'password': 'pw',
          'sni': 'cdn.example.com',
        },
      }).build(ConnectionMode.trojan);
      final proxy = proxyOutbound(build.config);
      expect(proxy['protocol'], 'trojan');
      final settings = proxy['settings'] as Map;
      expect([settings['address'], settings['port']], [
        'trojan.example.com',
        8443,
      ]);
      expect(settings['password'], 'pw');
      final stream = proxy['streamSettings'] as Map;
      expect(stream['security'], 'tls');
      expect(stream['tlsSettings'], {
        'serverName': 'cdn.example.com',
        'fingerprint': 'chrome',
      });
      expect(udpBlockRules(build.config), isEmpty);
    });

    test('Shadowsocks dials directly; the server IP needs no DNS', () async {
      final build = await builder({
        'shadowsocks': {
          'server': '192.0.2.5',
          'port': 8388,
          'method': 'chacha20-ietf-poly1305',
          'password': 'pw',
        },
      }).build(ConnectionMode.shadowsocks);
      final proxy = proxyOutbound(build.config);
      expect(proxy['protocol'], 'shadowsocks');
      final settings = proxy['settings'] as Map;
      expect([settings['address'], settings['method'], settings['password']], [
        '192.0.2.5',
        'chacha20-ietf-poly1305',
        'pw',
      ]);
      expect(udpBlockRules(build.config), isEmpty);
    });

    test('Hysteria 2 carries its auth in the QUIC network and SALAMANDER masks',
        () async {
      final build = await builder({
        'hysteria2': {
          'server': 'hy.example.com',
          'port': 443,
          'auth': 'secret',
          'obfsPassword': 'obfs',
          'portHopping': '20000-50000',
        },
      }).build(ConnectionMode.hysteria2);
      final proxy = proxyOutbound(build.config);
      expect(proxy['protocol'], 'hysteria');
      final stream = proxy['streamSettings'] as Map;
      expect(stream['network'], 'hysteria');
      expect(stream['hysteriaSettings'], {'version': 2, 'auth': 'secret'});
      expect(stream['security'], 'tls');
      expect(
        stream['tlsSettings'],
        containsPair('serverName', 'hy.example.com'),
      );
      final udp = ((stream['finalmask'] as Map)['udp'] as List)
          .whereType<Map>()
          .map((m) => m['type'])
          .toList();
      expect(udp, ['salamander', 'udphop']);
      expect(udpBlockRules(build.config), isEmpty);
    });

    test('VLESS Reality writes realitySettings and the vision flow', () async {
      final build = await builder({
        'reality': {
          'server': 'reality.example.com',
          'port': 443,
          'uuid': '11111111-2222-3333-4444-555555555555',
          'sni': 'www.microsoft.com',
          'publicKey': 'pbk-value',
          'shortId': 'abcd',
          'transport': 'tcp',
        },
      }).build(ConnectionMode.reality);
      final proxy = proxyOutbound(build.config);
      expect(proxy['protocol'], 'vless');
      final settings = proxy['settings'] as Map;
      expect(settings['id'], '11111111-2222-3333-4444-555555555555');
      expect(settings['flow'], 'xtls-rprx-vision');
      final stream = proxy['streamSettings'] as Map;
      expect(stream['security'], 'reality');
      expect(stream['realitySettings'], {
        'serverName': 'www.microsoft.com',
        'fingerprint': 'chrome',
        'publicKey': 'pbk-value',
        'shortId': 'abcd',
        'spiderX': '/',
        'show': false,
      });
      expect(udpBlockRules(build.config), isEmpty);
    });

    test('WireGuard writes its peer endpoint, keys and DNS IPs', () async {
      final build = await builder({
        'wireguard': {
          'server': 'wg.example.com',
          'port': 51820,
          'privateKey': 'sk',
          'publicKey': 'pk',
          'address': ['10.0.0.2/32'],
          'dns': ['10.0.0.1', 'not-an-ip'],
          'mtu': 1380,
        },
      }).build(ConnectionMode.wireguard);
      final proxy = proxyOutbound(build.config);
      expect(proxy['protocol'], 'wireguard');
      final settings = proxy['settings'] as Map;
      expect(settings['secretKey'], 'sk');
      expect(settings['address'], ['10.0.0.2/32']);
      expect(settings['mtu'], 1380);
      final peer = (settings['peers'] as List).single as Map;
      expect(peer['endpoint'], 'wg.example.com:51820');
      expect(peer['publicKey'], 'pk');
      expect(peer['allowedIPs'], ['0.0.0.0/0', '::/0']);
      expect(settings['remoteDNS'], ['10.0.0.1']);
      expect(udpBlockRules(build.config), isEmpty);
    });

    test('XDRIVE writes xdriveSettings with the Drive secrets and multiplex', () async {
      final build = await builder({
        'xdrive': {
          'server': '142.250.191.46',
          'port': 443,
          'uuid': '11111111-2222-3333-4444-555555555555',
          'encryption': 'mlkem768x25519plus.native.0rtt.client-key',
          'folder': '0AExampleFolderId',
          'clientId': 'cid',
          'clientSecret': 'csec',
          'refreshToken': 'rtok',
          'sni': 'www.google.com',
          'network': 'h3',
        },
      }).build(ConnectionMode.xdrive);
      final proxy = proxyOutbound(build.config);
      expect(proxy['protocol'], 'vless');
      final settings = proxy['settings'] as Map;
      expect(settings['id'], '11111111-2222-3333-4444-555555555555');
      expect(
        settings['encryption'],
        'mlkem768x25519plus.native.0rtt.client-key',
      );
      expect((settings['multiplex'] as Map)['maxInnerConns'], 128);
      final stream = proxy['streamSettings'] as Map;
      expect(stream['network'], 'xdrive');
      expect(stream['security'], 'tls');
      expect((stream['tlsSettings'] as Map)['alpn'], ['h3']);
      final xdrive = stream['xdriveSettings'] as Map;
      expect(xdrive['remoteFolder'], '0AExampleFolderId');
      expect(xdrive['service'], 'google-drive');
      expect(xdrive['secrets'], ['cid', 'csec', 'rtok']);
      expect(udpBlockRules(build.config), isEmpty);
    });

    test('an unconfigured type fails with a configure hint', () async {
      expect(
        () => builder({}).build(ConnectionMode.trojan),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Configure a Trojan server'),
          ),
        ),
      );
      expect(
        () => builder({}).build(ConnectionMode.reality),
        throwsA(isA<StateError>()),
      );
    });

    test('the worker type still refuses UDP; the direct types do not', () async {
      final workerBuild = await builder({}).build(ConnectionMode.worker);
      expect(udpBlockRules(workerBuild.config), isNotEmpty);
    });
  });

  group('TUIC and AnyTLS (sing-box helper)', () {
    test('settings read sparsely, round-trip and never export', () {
      const p = Profile();
      expect(p.tuic.isConfigured, isFalse);
      expect(p.anytls.isConfigured, isFalse);
      expect(p.toSparseJson().containsKey('tuic'), isFalse);

      final q = Profile.fromJson(const Profile().toJson())
          .updated('tuic.server', 'tuic.example.com')
          .updated('tuic.uuid', '11111111-2222-4333-8444-555555555555')
          .updated('tuic.password', 'pw')
          .updated('anytls.server', 'atls.example.com')
          .updated('anytls.password', 'pw2');
      expect(q.tuic.isConfigured, isTrue);
      expect(q.anytls.isConfigured, isTrue);
      expect(Profile.fromJson(q.toJson()).tuic.server, 'tuic.example.com');
      // Private like the other direct types: out of exported files.
      expect(q.toExportJson().containsKey('tuic'), isFalse);
      expect(q.toExportJson().containsKey('anytls'), isFalse);
      expect(
        q.keepingPrivate(Profile.fromJson(q.toExportJson())).tuic.password,
        'pw',
      );
    });

    test('the sing-box config is a local SOCKS inbound plus the TUIC outbound', () {
      final profile = Profile.fromJson(const Profile().toJson())
          .updated('tuic.server', 'tuic.example.com')
          .updated('tuic.port', 8443)
          .updated('tuic.uuid', 'uuid-1')
          .updated('tuic.password', 'pw')
          .updated('tuic.sni', 'cdn.example.com');
      final config = singboxConfigFor(ConnectionMode.tuic, profile);
      final inbound = (config['inbounds'] as List).single as Map;
      expect(inbound['type'], 'socks');
      expect(inbound['listen'], '127.0.0.1');
      expect(inbound['listen_port'], 1086);
      expect(inbound['udp'], isTrue);
      final outbound = (config['outbounds'] as List).single as Map;
      expect(outbound['type'], 'tuic');
      expect(outbound['server'], 'tuic.example.com');
      expect(outbound['server_port'], 8443);
      expect(outbound['uuid'], 'uuid-1');
      expect(outbound['password'], 'pw');
      final tls = outbound['tls'] as Map;
      expect(tls['server_name'], 'cdn.example.com');
      expect(tls['alpn'], ['h3']);
      expect((config['route'] as Map)['final'], 'server');
    });

    test('AnyTLS: password auth and no UDP on the inbound', () {
      final profile = Profile.fromJson(const Profile().toJson())
          .updated('anytls.server', 'at.example.com')
          .updated('anytls.password', 'pw');
      final config = singboxConfigFor(ConnectionMode.anytls, profile);
      final inbound = (config['inbounds'] as List).single as Map;
      expect(inbound['udp'], isFalse);
      final outbound = (config['outbounds'] as List).single as Map;
      expect(outbound['type'], 'anytls');
      expect(outbound['password'], 'pw');
      // Empty SNI falls back to the server address.
      expect((outbound['tls'] as Map)['server_name'], 'at.example.com');
    });

    test('the Xray side dials the local sing-box SOCKS', () async {
      final tuicBuild = await builder({
        'tuic': {
          'server': 'tuic.example.com',
          'port': 8443,
          'uuid': 'u',
          'password': 'p',
        },
      }).build(ConnectionMode.tuic);
      final proxy = proxyOutbound(tuicBuild.config);
      expect(proxy['protocol'], 'socks');
      final settings = proxy['settings'] as Map;
      expect(settings['address'], '127.0.0.1');
      expect(settings['port'], 1086);
      // TUIC carries UDP: no UDP block rule.
      expect(udpBlockRules(tuicBuild.config), isEmpty);

      final anytlsBuild = await builder({
        'anytls': {'server': 'at.example.com', 'password': 'p'},
      }).build(ConnectionMode.anytls);
      expect(
        proxyOutbound(anytlsBuild.config)['protocol'],
        'socks',
      );
      // AnyTLS is TCP only: UDP is refused.
      expect(udpBlockRules(anytlsBuild.config), isNotEmpty);
    });

    test('an unconfigured TUIC / AnyTLS fails with a configure hint', () {
      expect(
        () => builder({}).build(ConnectionMode.tuic),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Configure a TUIC server'),
          ),
        ),
      );
      expect(
        () => builder({}).build(ConnectionMode.anytls),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Configure an AnyTLS server'),
          ),
        ),
      );
    });
  });
}
