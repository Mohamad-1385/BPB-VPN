import 'dart:convert';

import 'package:bpb/services/subscription.dart';
import 'package:bpb/services/vpn_channel.dart';
import 'package:bpb/services/xray/models.dart';
import 'package:bpb/state/app_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The subscription connect path: the pre-connect ping decides the pick, dead
/// servers never reach the tunnel, and a pick that doesn't come up is dropped
/// for the next one (Realtime Sub / DNS Path both ride this path).
const vlessLink =
    'vless://6f0c3d7e-1b2a-4c5d-8e9f-0a1b2c3d4e5f@10.0.0.1:443'
    '?security=reality&type=tcp&sni=cloudflare.com&pbk=pbk&sid=01#fast';
const ssLink = 'ss://YWVzLTI1Ni1nY206c3Vw@10.0.0.6:8388#ss1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> ready({required Map<String, Object?> profile}) async {
    SharedPreferences.setMockInitialValues({'profile': jsonEncode(profile)});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    addTearDown(state.dispose);
    await state.init();
    return state;
  }

  /// Mocks the core channel, recording every `start` / `stop` the app sends.
  List<String> mockCore() {
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('bpb/core'), (
      call,
    ) async {
      switch (call.method) {
        case 'prepare':
          return true;
        case 'start':
          calls.add('start');
        case 'stop':
          calls.add('stop');
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel('bpb/core'),
        null,
      ),
    );
    return calls;
  }

  Map<String, Object?> profileWith(List<String> links) => {
    'realtime': {
      'url': 'https://example.com/sub',
      'refreshSeconds': 30,
      'links': links,
      'fetchedAt': DateTime.now().millisecondsSinceEpoch,
    },
  };

  Future<void> waitUntil(
    bool Function() ok, {
    int tries = 80,
  }) async {
    for (var i = 0; i < tries && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  test(
    'connect fails on a ping-dead subscription instead of dialing a corpse',
    () async {
      final previous = Subscription.pinger;
      addTearDown(() => Subscription.pinger = previous);
      Subscription.pinger = (host, port, timeout) async => null;
      final calls = mockCore();

      final state = await ready(
        profile: profileWith([vlessLink, ssLink]),
      );
      state.setMode(ConnectionMode.realtime);

      await state.connect();

      expect(state.status, VpnStatus.disconnected);
      expect(state.error, contains('ping'));
      expect(calls, isEmpty, reason: 'a dead pick must never reach the tunnel');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    },
  );

  test(
    'a pick that never comes up is dropped and the next server tried',
    () async {
      final previousPinger = Subscription.pinger;
      addTearDown(() => Subscription.pinger = previousPinger);
      final previousGrace = AppState.pickGrace;
      addTearDown(() => AppState.pickGrace = previousGrace);
      AppState.pickGrace = const Duration(milliseconds: 150);
      Subscription.pinger = (host, port, timeout) async => switch (host) {
        '10.0.0.1' => 30,
        '10.0.0.6' => 80,
        _ => null,
      };
      final calls = mockCore();

      final state = await ready(
        profile: profileWith([vlessLink, ssLink]),
      );
      state.setMode(ConnectionMode.realtime);

      await state.connect();
      expect(calls.where((c) => c == 'start'), hasLength(1));
      expect(state.profile.realtime.selected, vlessLink);

      // The pick never comes up: the watchdog blacklists it and reconnects
      // onto the other ping-alive server.
      await waitUntil(() => calls.where((c) => c == 'start').length == 2);
      expect(state.profile.realtime.selected, ssLink);

      // One more miss exhausts the tries: the session stops with a message
      // instead of sitting on "Connecting" forever.
      await waitUntil(() => state.status == VpnStatus.disconnected);
      expect(state.error, contains('connection check'));
      expect(calls.where((c) => c == 'start'), hasLength(3));
      expect(calls.where((c) => c == 'stop'), hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    },
  );

  test(
    'a Location whose servers are all dead still connects via the pool',
    () async {
      final previousPinger = Subscription.pinger;
      addTearDown(() => Subscription.pinger = previousPinger);
      // The chosen country (NZ, 14.1.32.0/19 in the geo table) never answers;
      // every other server in the pool does.
      Subscription.pinger = (host, port, timeout) async =>
          host == '14.1.32.1' ? null : 30;
      final calls = mockCore();

      final state = await ready(
        profile: profileWith([
          'vless://6f0c3d7e-1b2a-4c5d-8e9f-0a1b2c3d4e5f@14.1.32.1:443'
              '?security=reality&type=tcp&sni=cloudflare.com&pbk=pbk&sid=01#nz',
          vlessLink,
        ]),
      );
      state.setMode(ConnectionMode.realtime);
      state.setExitRegion('NZ');

      await state.connect();

      // The Location's own slice was tried first and came back dead, so the
      // pick fell back to the rest of the pool: a picked Location connects.
      expect(state.error, isNull);
      expect(state.profile.realtime.selected, vlessLink);
      expect(calls.where((c) => c == 'start'), hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    },
  );

  test('the cut Auto / Instant / Free picks land on Premium', () async {
    final previousPinger = Subscription.pinger;
    addTearDown(() => Subscription.pinger = previousPinger);
    Subscription.pinger = (host, port, timeout) async => 30;

    final state = await ready(profile: profileWith([vlessLink]));
    for (final legacy in const [
      ConnectionMode.auto,
      ConnectionMode.instant,
      ConnectionMode.free,
    ]) {
      state.setMode(legacy);
      expect(state.mode, ConnectionMode.premium, reason: legacy.name);
    }
    // The Aether family is one type now, and it leads the list.
    expect(state.availableModes, isNot(contains(ConnectionMode.auto)));
    expect(state.availableModes, isNot(contains(ConnectionMode.instant)));
    expect(state.availableModes, isNot(contains(ConnectionMode.free)));
    expect(state.availableModes.first, ConnectionMode.premium);
    expect(state.availableModes, contains(ConnectionMode.dnsPath));
  });
}
