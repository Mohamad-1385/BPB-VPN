import 'package:bpb/models/settings.dart';
import 'package:bpb/services/xray/models.dart';
import 'package:bpb/state/app_state.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // Plain tests: the platform channels below need the binding initialized.
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> ready() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    addTearDown(state.dispose);
    await state.init();
    return state;
  }

  test('a Location choice pins Psiphon and the country, fastest clears it', () async {
    final state = await ready();
    state.setMode(ConnectionMode.serverless);
    // Serverless's DNS mode has no exit to choose; use the one that does.
    state.setServerlessMode(ServerlessMode.domainFronting);
    state.setExitNode(ExitNode.worker);
    expect(state.exitNode, ExitNode.worker);

    state.setExitLocation('DE');
    expect(state.exitNode, ExitNode.psiphon);
    expect(state.device.exitRegion, 'DE');

    // The country is honoured by the region-capable exit; empty means any region.
    state.setExitLocation('');
    expect(state.device.exitRegion, '');
    expect(state.exitNode, ExitNode.psiphon);
    // Let init's unawaited refreshes finish before the teardown disposes the state.
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  test('connectFastest switches to the best-measured type and clears the pins', () async {
    final state = await ready();
    state.setMode(ConnectionMode.serverless);
    state.setExitLocation('DE');
    state.modeLatency[ConnectionMode.serverless] = 80;
    state.modeLatency[ConnectionMode.tor] = 25;

    await state.connectFastest();

    expect(state.mode, ConnectionMode.tor);
    expect(state.device.exitRegion, '');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  test('connectFastest keeps the current type when nothing was measured yet', () async {
    final state = await ready();
    state.setMode(ConnectionMode.serverless);

    await state.connectFastest();

    expect(state.mode, ConnectionMode.serverless);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
}
