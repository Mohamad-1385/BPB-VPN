import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bpb/models/settings.dart';
import 'package:bpb/services/geo_country.dart';
import 'package:bpb/services/psiphon_regions.dart';
import 'package:bpb/services/subscription.dart';
import 'package:bpb/services/xray/models.dart';
import 'package:bpb/services/xray/xray_config_builder.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Realtime subscription type: decoding, live ranking and the config build.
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

Map<String, dynamic> proxyOutbound(Map<String, dynamic> config) {
  final outbounds = (config['outbounds'] as List).whereType<Map<String, dynamic>>();
  return outbounds.firstWhere((o) => o['tag'] == 'proxy');
}

const vlessLink =
    'vless://6f0c3d7e-1b2a-4c5d-8e9f-0a1b2c3d4e5f@10.0.0.1:443'
    '?security=reality&type=tcp&sni=cloudflare.com&pbk=pbk&sid=01#fast';
const ssLink = 'ss://YWVzLTI1Ni1nY206c3Vw@10.0.0.6:8388#ss1';
const hy2Link = 'hysteria2://secret@10.0.0.7:8443?sni=cdn.example.com';

String vmessLink(String host) => 'vmess://${base64.encode(
  utf8.encode(
    jsonEncode({
      'v': '2',
      'ps': 'vm',
      'add': host,
      'port': '443',
      'id': '11111111-2222-4333-8444-555555555555',
      'aid': '0',
      'net': 'ws',
      'host': 'cdn.example.com',
      'path': '/ws',
    }),
  ),
)}';

void main() {
  test('decodeLinks: plain lists, base64 wrapping and junk lines', () {
    const plain = '$vlessLink\nnot a link\n$ssLink\n';
    expect(Subscription.decodeLinks(plain), [vlessLink, ssLink]);

    final wrapped = base64.encode(utf8.encode('$hy2Link\n$vlessLink\n'));
    expect(Subscription.decodeLinks(wrapped), [hy2Link, vlessLink]);

    expect(Subscription.decodeLinks(''), isEmpty);
    expect(Subscription.decodeLinks('!!! not base64 at all !!!'), isEmpty);
  });

  test('endpoints for every subscription protocol', () {
    expect(Subscription.endpointOf(vlessLink), ('10.0.0.1', 443));
    expect(Subscription.endpointOf(vmessLink('10.0.0.5')), ('10.0.0.5', 443));
    expect(Subscription.endpointOf(ssLink), ('10.0.0.6', 8388));
    expect(Subscription.endpointOf(hy2Link), ('10.0.0.7', 8443));
    expect(Subscription.endpointOf('nonsense'), isNull);
  });

  test('pingAll ranks live; unreachable servers drop out', () async {
    final previous = Subscription.pinger;
    addTearDown(() => Subscription.pinger = previous);
    Subscription.pinger = (host, port, timeout) async => switch (host) {
      '10.0.0.1' => 90,
      '10.0.0.6' => 14,
      _ => null, // 10.0.0.7 refuses: it must not win by defaulting to 0.
    };

    final rtt = await Subscription.pingAll([vlessLink, ssLink, hy2Link]);
    expect(rtt.keys, {vlessLink, ssLink});
    expect(Subscription.fastest(rtt), ssLink);
    expect(await Subscription.fastestLink(const []), isNull);
  });

  test('pingAll bounds a hung server instead of stalling the sweep', () async {
    final previous = Subscription.pinger;
    addTearDown(() => Subscription.pinger = previous);
    final hang = Completer<int?>();
    Subscription.pinger = (host, port, timeout) async {
      // A lookup that never answers: Socket.connect's timeout can't see it,
      // so pingAll's own deadline has to.
      if (host == '10.0.0.9') return hang.future;
      return 7;
    };
    const hungLink =
        'vless://6f0c3d7e-1b2a-4c5d-8e9f-0a1b2c3d4e5f@10.0.0.9:443#h';
    final rtt = await Subscription.pingAll(
      [hungLink, ssLink],
      timeout: const Duration(milliseconds: 40),
    );
    expect(rtt.keys, unorderedEquals([ssLink]));
    expect(rtt[ssLink], 7);
  });

  test('profile: realtime settings round-trip sparsely and never export', () {
    const empty = Profile();
    expect(empty.realtime.isConfigured, isTrue); // the shipped default URL
    expect(empty.toSparseJson().containsKey('realtime'), isFalse);

    final p = Profile.fromJson(const Profile().toJson())
        .updated('realtime.url', 'https://example.com/sub')
        .updated('realtime.refreshSeconds', 60)
        .updated('realtime.links', [vlessLink, ssLink])
        .updated('realtime.selected', vlessLink)
        .updated('realtime.fetchedAt', 1234);
    expect(p.realtime.refreshSeconds, 60);
    expect(p.realtime.links, [vlessLink, ssLink]);
    expect(Profile.fromJson(p.toJson()).realtime.selected, vlessLink);
    // The server list is device data: out of exported files, back after import.
    expect(p.toExportJson().containsKey('realtime'), isFalse);
    final restored = p.keepingPrivate(Profile.fromJson(p.toExportJson()));
    expect(restored.realtime.links, [vlessLink, ssLink]);
    expect(restored.realtime.selected, vlessLink);
  });

  test('the picked link becomes the proxy outbound', () async {
    final build = await builder({
      'realtime': {
        'url': 'https://example.com/sub',
        'refreshSeconds': 30,
        'links': [vmessLink('10.0.0.5'), ssLink],
        'fetchedAt': 1,
        'selected': vmessLink('10.0.0.5'),
      },
    }).build(ConnectionMode.realtime);
    final proxy = proxyOutbound(build.config);
    expect(proxy['protocol'], 'vmess');
    final settings = proxy['settings'] as Map;
    expect(settings['address'], '10.0.0.5');
    expect(settings['port'], 443);
    // No chain exit: the subscription server dials straight out.
    final tags = (build.config['outbounds'] as List)
        .whereType<Map>()
        .map((o) => o['tag'])
        .toList();
    expect(tags, isNot(contains('exit-dialer')));
  });

  test('DNS Path: the subscription dial rides the local DoH engine', () async {
    final build = await builder({
      'realtime': {
        'url': 'https://example.com/sub',
        'refreshSeconds': 30,
        'links': [ssLink],
        'fetchedAt': 1,
        'selected': ssLink,
      },
    }).build(ConnectionMode.dnsPath);
    // The engine config the Go core (core/dnsengine) starts next to Xray...
    final engine = build.config['bpbDnsEngine'] as Map<String, dynamic>;
    expect(engine['listen'], '127.0.0.1:1053');
    expect((engine['servers'] as List).first, contains('dns-query'));
    // ...and Xray's DNS hands its queries to that listener first.
    final dnsServers = (build.config['dns'] as Map)['servers'] as List;
    final pathServer = dnsServers
        .cast<Map>()
        .firstWhere((server) => server['tag'] == 'dns-path');
    expect(pathServer['address'], '127.0.0.1');
    expect(pathServer['port'], 1053);
    // The connection itself is the same subscription dial as Realtime.
    expect(proxyOutbound(build.config)['protocol'], 'shadowsocks');
  });

  test('Premium: the ranked pool rides the balancer with both engines', () async {
    final build = await builder({
      'realtime': {
        'url': 'https://example.com/sub',
        'refreshSeconds': 30,
        'links': [vmessLink('10.0.0.5'), ssLink, hy2Link],
        'fetchedAt': 1,
        'selected': ssLink,
        'ranked': [ssLink, vmessLink('10.0.0.5'), hy2Link],
      },
    }).build(ConnectionMode.premium);
    final config = build.config;
    final tags = [
      for (final o in (config['outbounds'] as List).whereType<Map>()) o['tag'],
    ];
    expect(tags, containsAll(['proxy-0', 'proxy-1', 'proxy-2']));
    // The leastPing balancer over proxy-* is what switches on its own when one
    // of the pool's servers dies.
    final routing = config['routing'] as Map;
    expect((routing['balancers'] as List).single['selector'], ['proxy']);
    expect(config['burstObservatory'], isNotNull);
    // Both local engines ride along: encrypted DNS and the path guard watching
    // exactly the pool's endpoints.
    expect((config['bpbDnsEngine'] as Map)['listen'], '127.0.0.1:1053');
    final guard = config['bpbPathGuard'] as Map;
    expect(guard['listen'], '127.0.0.1:1055');
    final targets = (guard['targets'] as List).whereType<Map>().toList();
    expect(targets, hasLength(3));
    expect(targets.first['tag'], 'proxy-0');
    expect(targets.first['port'], isA<int>());
    // No chain exit: the pool dials straight out.
    expect(tags, isNot(contains('exit-dialer')));
  });

  test('GeoCountry resolves menu countries from the bundled table', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Object? loadError;
    try {
      await GeoCountry.ensureLoaded();
    } catch (e) {
      loadError = e;
    }
    expect(loadError, isNull, reason: 'geo table failed to load: $loadError');
    expect(
      GeoCountry.tableSize,
      (49, 137232),
      reason: 'the table parsed to the wrong shape',
    );
    expect(GeoCountry.of('8.8.8.8'), 'US', reason: 'lookup over the table failed');
    // A non-menu country (the subscription has servers there too) reads as null:
    // it just can't be picked as a Location.
    expect(GeoCountry.of('185.164.175.52'), isNull);
    expect(GeoCountry.of('not-an-ip'), isNull);
  });

  test('PsiphonRegions decodes packed hex entries (gzip and plain)', () {
    const entry = '{"ipAddress":"192.0.2.1","region":"de","sshPort":443}';
    const packed = '192.0.2.1 443 tag c2g= $entry';
    final hex = [
      for (final b in utf8.encode(packed)) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    final fromGzip = PsiphonRegions.parse(gzip.encode(utf8.encode('$hex\n')));
    expect(fromGzip, contains('DE'));
    final fromPlain = PsiphonRegions.parse(utf8.encode('$hex\n'));
    expect(fromPlain, contains('DE'));
    // A region outside the menu's countries is dropped by the caller, not here.
    expect(PsiphonRegions.parse(utf8.encode('$hex\n')), isNot(contains('XX')));
  });

  test('without any fetched servers the connect fails with a hint', () {
    expect(
      () => builder({
        'realtime': {'url': 'https://example.com/sub', 'refreshSeconds': 30},
      }).build(ConnectionMode.realtime),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('refresh the subscription'),
        ),
      ),
    );
  });
}
