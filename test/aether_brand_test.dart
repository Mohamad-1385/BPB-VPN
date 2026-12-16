import 'package:bpb/services/xray/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Aether is a display brand for the existing worker mode',
    () {
      expect(ConnectionMode.worker.name, 'worker');
      expect(ConnectionMode.worker.label, 'Aether');
      expect(ConnectionMode.worker.needsWorker, isTrue);
    },
  );
}
