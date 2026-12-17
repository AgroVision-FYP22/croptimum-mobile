import 'package:croptimum_device_runtime/croptimum_device_runtime.dart';
import 'package:croptimum_mobile/app/android_resource_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('decodes typed readings from one targeted Android sample', () async {
    const channel = MethodChannel('org.croptimum.mobile/resources');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'sample');
      expect(call.arguments, ['memory', 'connectivity', 'thermal', 'storage']);
      return {
        'memory': {
          'availableBytes': 5 * 1024 * 1024 * 1024,
          'lowMemory': false,
        },
        'connectivity': {'connected': true, 'networkId': 9, 'metered': true},
        'thermal': 3,
        'storage': 4096,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final samples = await const AndroidResourceSource().sample({
      ResourceSignal.memory,
      ResourceSignal.connectivity,
      ResourceSignal.thermal,
      ResourceSignal.storage,
    });
    final memory = samples[0].value as MemoryState;
    final connectivity = samples[1].value as ConnectivityState;
    expect(memory.availableBytes, 5 * 1024 * 1024 * 1024);
    expect(memory.processRssBytes, isNull);
    expect(connectivity.metered, true);
    expect(connectivity.validated, isNull);
    expect(samples[2].value, ThermalStatus.severe);
    expect(samples[3].value, 4096);
  });
}
