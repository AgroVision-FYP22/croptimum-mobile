import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/flutter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/manifests.dart';

Matcher fails(PortErrorCode code) =>
    throwsA(isA<PortException>().having((e) => e.code, 'code', code));

/// These stop before the native library is needed; the real model runs in
/// `litert_model_test.dart`.
void main() {
  final manifest = VisionManifest.fromJson(manifestJson());
  final input = Int8List(12);

  test('refuses a model that does not match the manifest', () async {
    final engine = LiteRtInferenceEngine(
      manifest: manifest,
      loadModel: () async => Uint8List(4),
    );

    await expectLater(engine.run(input), fails(PortErrorCode.corrupt));
  });

  test('reports a model that cannot be loaded, and tries again', () async {
    var loads = 0;
    final engine = LiteRtInferenceEngine(
      manifest: manifest,
      loadModel: () async {
        loads++;
        throw StateError('no asset');
      },
    );

    await expectLater(engine.run(input), fails(PortErrorCode.unavailable));
    await expectLater(engine.run(input), fails(PortErrorCode.unavailable));

    expect(loads, 2);
  });

  test('closes without ever loading, and then refuses to run', () async {
    final engine = LiteRtInferenceEngine(
      manifest: manifest,
      loadModel: () async => fail('must not load'),
    );

    await engine.close();

    await expectLater(engine.run(input), fails(PortErrorCode.unavailable));
  });

  test('closes after a failed load', () async {
    final engine = LiteRtInferenceEngine(
      manifest: manifest,
      loadModel: () async => Uint8List(4),
    );
    final run = expectLater(engine.run(input), fails(PortErrorCode.corrupt));

    await engine.close();

    await run;
  });
}
