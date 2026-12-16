import 'package:bpb/models/settings.dart';
import 'package:bpb/state/app_state.dart';
import 'package:bpb/ui/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows exit location selection before connecting with Psiphon', (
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

    expect(find.text('EXIT LOCATION'), findsOneWidget);
    expect(find.text('Fastest available'), findsOneWidget);

    await tester.tap(find.text('Fastest'));
    await tester.pumpAndSettle();
    expect(find.text('Japan'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('does not show an exit region for the default worker route', (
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

    expect(find.text('EXIT LOCATION'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
