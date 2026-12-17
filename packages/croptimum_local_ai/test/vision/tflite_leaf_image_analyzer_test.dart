import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/flutter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_clock.dart';
import '../fakes/fake_vision_parts.dart';
import '../support/images.dart';
import '../support/manifests.dart';

const _long = Duration(seconds: 20);

const _crops = {
  'Tomato___Late_blight': Crop.tomato,
  'Tomato___healthy': Crop.tomato,
  'Potato___Late_blight': Crop.potato,
  'Not_in_the_model': Crop.capsicum,
};

Matcher fails(PortErrorCode code) =>
    throwsA(isA<PortException>().having((e) => e.code, 'code', code));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final photo = png(checkerboard(128, square: 16));
  late FakeArtifactStore store;
  late FakeImageDecoder decoder;
  late FakeInferenceEngine engine;
  late FakeClock clock;

  setUp(() {
    clock = FakeClock();
    store = FakeArtifactStore(photo);
    decoder = FakeImageDecoder(checkerboard(128, square: 16));
    // Indices 1 and 2 are tomato; 2 is the stronger.
    engine = FakeInferenceEngine([90, 10, 14, 30, 0]);
  });

  TfliteLeafImageAnalyzer analyzer({
    ImageDecoder? withDecoder,
    OffThread? offThread,
  }) => TfliteLeafImageAnalyzer(
    manifest: VisionManifest.fromJson(manifestJson()),
    cropByVisualLabel: _crops,
    store: store,
    decoder: withDecoder ?? decoder,
    engine: engine,
    clock: clock,
    startTimer: clock.startTimer,
    offThread: offThread ?? Isolate.run,
  );

  Future<ImageAssessment> assess(
    TfliteLeafImageAnalyzer subject,
    ArtifactRef ref,
  ) => subject.assess(ref, timeout: _long);

  Future<void> expectRejected(ArtifactRef ref, ImageIssue issue) async {
    final result = await assess(analyzer(), ref);
    expect(result.quality, ImageQuality.rejected);
    expect(result.reasons, [issue]);
    expect(engine.inputs, isEmpty);
  }

  group('coverage', () {
    test('lists the visual labels of each crop the model has', () async {
      final coverage = await analyzer().coverage();

      expect(coverage.modelId, 'test-model');
      expect(coverage.modelVersion, '1');
      expect(coverage.labelsByCrop, {
        Crop.tomato: ['Tomato___Late_blight', 'Tomato___healthy'],
        Crop.potato: ['Potato___Late_blight'],
      });
    });

    test('exposes the preprocessing hash for logs', () {
      expect(analyzer().preprocessingHash, hasLength(64));
    });
  });

  group('assess and classify', () {
    test('scores the crop from one read and one decode', () async {
      final subject = analyzer();
      final ref = refFor(photo);

      expect((await assess(subject, ref)).quality, ImageQuality.ok);
      final scores = await subject.classify(ref, Crop.tomato, timeout: _long);

      expect(
        [for (final s in scores) s.visualLabel],
        ['Tomato___healthy', 'Tomato___Late_blight'],
      );
      expect(scores.fold(0.0, (sum, s) => sum + s.score), closeTo(1, 1e-6));
      expect(engine.inputs.single, isA<Int8List>());
      expect(engine.inputs.single.lengthInBytes, 2 * 2 * 3);
      expect((store.reads, decoder.decodes), (1, 1));
    });

    test('works end to end with the real decoder', () async {
      final subject = analyzer(withDecoder: const FlutterImageDecoder());
      final ref = refFor(photo);

      expect((await assess(subject, ref)).quality, ImageQuality.ok);
      final scores = await subject.classify(ref, Crop.potato, timeout: _long);

      expect(scores.single.visualLabel, 'Potato___Late_blight');
      expect(scores.single.score, 1);
    });

    test('lets the pixels go once they are preprocessed', () async {
      final subject = analyzer();
      final ref = refFor(photo);

      await subject.classify(ref, Crop.tomato, timeout: _long);
      await subject.classify(ref, Crop.tomato, timeout: _long);

      expect(decoder.decodes, 2);
    });

    test('does not reuse pixels under another description', () async {
      final subject = analyzer();
      await assess(subject, refFor(photo));

      final result = await assess(subject, refFor(photo, mime: 'image/jpeg'));

      expect(result.quality, ImageQuality.rejected);
      expect(result.reasons, [ImageIssue.corrupt]);
    });

    test('degraded and rejected photos give their reason', () async {
      decoder.image = grey(128, 128, (_, _) => 0);

      await expectRejected(refFor(photo), ImageIssue.tooDark);
    });
  });

  group('limits', () {
    test('rejects too many bytes before reading them', () async {
      await expectRejected(
        refFor(photo, length: 5 * 1024 * 1024 + 1),
        ImageIssue.tooLarge,
      );
      expect(store.reads, 0);
    });

    test('rejects a store that returns too many bytes', () async {
      store.bytes = Uint8List(5 * 1024 * 1024 + 1);

      await expectRejected(refFor(photo), ImageIssue.tooLarge);
    });

    for (final (name, width, height, issue) in [
      ('too many pixels', 5000, 5000, ImageIssue.tooLarge),
      ('a short side', 63, 500, ImageIssue.tooSmall),
      // The product of these sides is negative in 64-bit arithmetic.
      ('sides that overflow', 0xC0000000, 0xC0000000, ImageIssue.tooLarge),
    ]) {
      test('rejects $name from the header, before decoding', () async {
        final bytes = Uint8List.fromList(photo.sublist(0, 33));
        ByteData.sublistView(bytes)
          ..setUint32(16, width)
          ..setUint32(20, height);
        store.bytes = bytes;

        await expectRejected(refFor(bytes), issue);
        expect(decoder.decodes, 0);
      });
    }

    test('rejects bytes that are not the declared type', () async {
      await expectRejected(
        refFor(photo, mime: 'image/webp'),
        ImageIssue.corrupt,
      );
    });

    test('rejects bytes that are no image', () async {
      store.bytes = Uint8List.fromList('GIF89a, not supported'.codeUnits);

      await expectRejected(refFor(store.bytes), ImageIssue.corrupt);
    });

    test('rejects a photo whose digest differs', () async {
      await expectRejected(refFor(photo, sha: '0' * 64), ImageIssue.corrupt);
      expect(decoder.decodes, 0);
    });

    test('rejects a photo whose length differs', () async {
      await expectRejected(
        refFor(photo, length: photo.length - 1),
        ImageIssue.corrupt,
      );
    });

    test('rejects a photo that will not decode', () async {
      decoder.fails = true;

      await expectRejected(refFor(photo), ImageIssue.corrupt);
    });
  });

  group('failures', () {
    Future<List<LabelScore>> classify(
      TfliteLeafImageAnalyzer subject, {
      ArtifactRef? ref,
      Crop crop = Crop.tomato,
      Duration timeout = _long,
    }) => subject.classify(ref ?? refFor(photo), crop, timeout: timeout);

    test('refuses a crop the model does not cover, unread', () async {
      await expectLater(
        classify(analyzer(), crop: Crop.capsicum),
        fails(PortErrorCode.invalidArgument),
      );
      expect(store.reads, 0);
    });

    test('refuses to classify an unreadable photo', () async {
      await expectLater(
        classify(analyzer(), ref: refFor(photo, sha: '0' * 64)),
        fails(PortErrorCode.corrupt),
      );
    });

    test('refuses to classify a photo over the limits', () async {
      await expectLater(
        classify(analyzer(), ref: refFor(photo, length: 6 * 1024 * 1024)),
        fails(PortErrorCode.invalidArgument),
      );
    });

    test('reports a store that fails as unavailable', () async {
      store.error = StateError('gone');

      await expectLater(
        analyzer().assess(refFor(photo), timeout: _long),
        fails(PortErrorCode.unavailable),
      );
    });

    test('passes on what the store says went wrong', () async {
      store.error = PortException(PortErrorCode.corrupt);

      await expectLater(classify(analyzer()), fails(PortErrorCode.corrupt));
    });

    test('reports an engine that fails as unavailable', () async {
      engine.error = StateError('native');

      await expectLater(classify(analyzer()), fails(PortErrorCode.unavailable));
    });

    test('passes on what the engine says went wrong', () async {
      engine.error = PortException(PortErrorCode.corrupt);

      await expectLater(classify(analyzer()), fails(PortErrorCode.corrupt));
    });

    test('refuses an output that is not one value per label', () async {
      engine.output = [1, 2, 3];

      await expectLater(classify(analyzer()), fails(PortErrorCode.corrupt));
    });

    for (final (stage, call, crop) in [
      ('hashing and header reading', 1, null),
      ('the quality check', 2, null),
      ('preprocessing', 2, Crop.tomato),
    ]) {
      test('reports an Error in $stage as unavailable', () async {
        final worker = FakeOffThread(failing: call);
        final subject = analyzer(offThread: worker.run);

        await expectLater(
          crop == null
              ? subject.assess(refFor(photo), timeout: _long)
              : classify(subject, crop: crop),
          fails(PortErrorCode.unavailable),
        );
        expect(worker.calls, call);
        expect(engine.inputs, isEmpty);
      });
    }

    for (final (name, thrown) in [
      ('an Error', StateError('codec') as Object),
      ('an unexpected Exception', const FormatException('codec')),
    ]) {
      test('reports $name from the decoder as unavailable', () async {
        decoder.error = thrown;

        await expectLater(
          analyzer().assess(refFor(photo), timeout: _long),
          fails(PortErrorCode.unavailable),
        );
        await expectLater(
          classify(analyzer()),
          fails(PortErrorCode.unavailable),
        );
      });
    }

    test('reports a model that fails to close as unavailable', () async {
      engine.closeError = StateError('native');

      await expectLater(analyzer().close(), fails(PortErrorCode.unavailable));
    });

    test('leaves no timer running once it has answered', () async {
      await classify(analyzer());

      expect(clock.pendingTimers, 0);
    });

    test('stops between steps once the deadline has passed', () async {
      store.onRead = () => clock.advance(const Duration(seconds: 2));
      final subject = analyzer();

      await expectLater(
        classify(subject, timeout: const Duration(seconds: 1)),
        fails(PortErrorCode.timeout),
      );
      await subject.close();

      expect(decoder.decodes, 0);
      expect(engine.inputs, isEmpty);
    });

    test('answers while the engine still runs, and never runs two', () async {
      final gate = Completer<void>();
      engine.gate = gate.future;
      final subject = analyzer();

      final first = expectLater(
        classify(subject, timeout: const Duration(seconds: 1)),
        fails(PortErrorCode.timeout),
      );
      await engine.started;
      clock.advance(const Duration(seconds: 1));
      await first;
      final second = classify(subject);
      await pumpEventQueue();
      expect(engine.inputs, hasLength(1));

      engine.gate = null;
      gate.complete();
      expect(await second, hasLength(2));
      expect(engine.mostRunning, 1);
    });

    test('never starts a call that expired while queued', () async {
      final gate = Completer<void>();
      engine.gate = gate.future;
      final subject = analyzer();
      final first = classify(subject);
      final second = expectLater(
        classify(subject, timeout: const Duration(seconds: 1)),
        fails(PortErrorCode.timeout),
      );

      clock.advance(const Duration(seconds: 1));
      await second;
      gate.complete();
      await first;
      await subject.close();

      expect(engine.inputs, hasLength(1));
      expect(store.reads, 1);
    });

    test('close waits for the running call and releases the model', () async {
      final gate = Completer<void>();
      engine.gate = gate.future;
      final subject = analyzer();
      final running = classify(subject);
      final closing = subject.close();
      await pumpEventQueue();
      expect(engine.closed, isFalse);

      gate.complete();
      await running;
      await closing;

      expect(engine.closed, isTrue);
      await expectLater(classify(subject), fails(PortErrorCode.unavailable));
    });
  });
}
