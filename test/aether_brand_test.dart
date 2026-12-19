import 'package:bpb/services/xray/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Aether is a display brand for the existing worker mode', () {
    expect(ConnectionMode.worker.name, 'worker');
    expect(ConnectionMode.worker.label, 'Aether');
    expect(ConnectionMode.worker.needsWorker, isTrue);
    expect(ConnectionMode.worker.hasVariants, isTrue);
  });

  test('the direct server types are direct, UDP-carrying tunnels', () {
    const direct = [
      ConnectionMode.shadowsocks,
      ConnectionMode.trojan,
      ConnectionMode.hysteria2,
      ConnectionMode.reality,
      ConnectionMode.wireguard,
      ConnectionMode.xdrive,
      ConnectionMode.tuic,
      ConnectionMode.anytls,
      ConnectionMode.realtime,
      ConnectionMode.dnsPath,
      ConnectionMode.auto,
      ConnectionMode.premium,
      ConnectionMode.instant,
      ConnectionMode.free,
    ];
    for (final mode in direct) {
      expect(mode.isDirectServer, isTrue, reason: mode.name);
      expect(mode.verifiesConnection, isTrue, reason: mode.name);
      expect(mode.needsWorker, isFalse, reason: mode.name);
      expect(mode.hasVariants, isFalse, reason: mode.name);
    }
    expect(
      ConnectionMode.values.where((m) => m.isDirectServer),
      direct,
    );
    // AnyTLS is the one direct type without UDP: its outbound is TLS only.
    const udp = [
      ConnectionMode.shadowsocks,
      ConnectionMode.trojan,
      ConnectionMode.hysteria2,
      ConnectionMode.reality,
      ConnectionMode.wireguard,
      ConnectionMode.xdrive,
      ConnectionMode.tuic,
      ConnectionMode.realtime,
      ConnectionMode.dnsPath,
      ConnectionMode.auto,
      ConnectionMode.premium,
      ConnectionMode.instant,
      ConnectionMode.free,
    ];
    for (final mode in udp) {
      expect(mode.carriesUdp, isTrue, reason: mode.name);
    }
    expect(ConnectionMode.anytls.carriesUdp, isFalse);
    expect(ConnectionMode.worker.carriesUdp, isFalse);
    expect(ConnectionMode.ssh.carriesUdp, isFalse);
    expect(ConnectionMode.tor.carriesUdp, isFalse);
  });
}
