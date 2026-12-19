import 'package:bpb/models/settings.dart';
import 'package:bpb/services/xray/models.dart';
import 'package:bpb/state/app_state.dart';
import 'package:bpb/ui/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('home shows the Aether header, cards and traffic', (
    tester,
  ) async {
    final state = AppState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pump();

    expect(find.text('AETHER'), findsOneWidget);
    expect(find.text('PRIVATE NETWORK'), findsOneWidget);
    expect(find.text('Connection'), findsOneWidget);
    expect(find.text('DISCONNECTED'), findsOneWidget);
    // A fresh install ships the Realtime subscription configured, so it is the default
    // type; like the other direct types it offers its exits (Default / Psiphon / Tor).
    expect(find.text('Exit Node'), findsOneWidget);
    expect(find.text('Location'), findsOneWidget);
    // The aurora background sits behind the scroll view without errors.
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home still shows exit location selection with Psiphon', (
    tester,
  ) async {
    final state = AppState()
      ..device = const DeviceSettings(connectionType: 'psiphon');
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pump();

    expect(find.text('Location'), findsOneWidget);
    expect(find.text('Exit Node'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('an unconfigured direct type is not offered, a configured one is', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    addTearDown(state.dispose);
    await state.init();

    expect(state.availableModes.contains(ConnectionMode.trojan), isFalse);

    state.write('trojan.server', 'trojan.example.com');
    state.write('trojan.password', 'pw');
    expect(state.profile.trojan.isConfigured, isTrue);
    expect(state.availableModes.contains(ConnectionMode.trojan), isTrue);
    // The other types stay hidden until they are configured too.
    expect(state.availableModes.contains(ConnectionMode.hysteria2), isFalse);
    expect(state.availableModes.contains(ConnectionMode.wireguard), isFalse);
  });
}
