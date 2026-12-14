import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:crypto/crypto.dart';

import 'decoded_image.dart';
import 'image_decoder.dart';
import 'image_header.dart';
import 'image_limits.dart';
import 'image_source.dart';
import 'inference_engine.dart';
import 'postprocess.dart';
import 'preprocessor.dart';
import 'quality_checker.dart';
import 'vision_config.dart';
import 'vision_manifest.dart';

/// Runs CPU-heavy [work] away from the calling isolate.
typedef OffThread = Future<R> Function<R>(R Function() work);

/// Starts a one-shot timer, as [Timer.new] does.
typedef TimerFactory = Timer Function(Duration delay, void Function() onExpiry);

/// The on-device `LeafImageAnalyzer`. Calls are served one at a time, and
/// every failure is a [PortException].
///
/// A call that times out keeps its place until the work it started ends, so two
/// inferences never overlap.
final class TfliteLeafImageAnalyzer implements LeafImageAnalyzer {
  /// [cropByVisualLabel] comes from the knowledge pack and says which crop each
  /// visual label belongs to. [clock] and [startTimer] measure the timeouts.
  TfliteLeafImageAnalyzer({
    required VisionManifest manifest,
    required Map<String, Crop> cropByVisualLabel,
    required this._store,
    required this._decoder,
    required this._engine,
    VisionConfig? config,
    Clock? clock,
    this._startTimer = Timer.new,
    this._offThread = Isolate.run,
  }) : _manifest = manifest,
       _labelsByCrop = _group(manifest, cropByVisualLabel),
       _config = config ?? VisionConfig(),
       _clock = clock ?? SystemClock();

  final VisionManifest _manifest;

  /// Per crop, output index to visual label.
  final Map<Crop, Map<int, String>> _labelsByCrop;
  final ArtifactStore _store;
  final ImageDecoder _decoder;
  final InferenceEngine _engine;
  final VisionConfig _config;
  final Clock _clock;
  final TimerFactory _startTimer;
  final OffThread _offThread;

  /// The last photo decoded, kept from `assess` for `classify`.
  (_PhotoKey, DecodedImage)? _decoded;
  Future<void> _queue = Future.value();
  bool _closed = false;

  /// Identifies the preprocessing, for logs.
  String get preprocessingHash => _manifest.preprocessingHash;

  @override
  Future<VisionCoverage> coverage() async => VisionCoverage(
    modelId: _manifest.modelId,
    modelVersion: _manifest.modelVersion,
    labelsByCrop: {
      for (final MapEntry(:key, :value) in _labelsByCrop.entries)
        key: [...value.values],
    },
  );

  @override
  Future<ImageAssessment> assess(
    ArtifactRef photo, {
    required Duration timeout,
  }) => _queued(timeout, (deadline) async {
    switch (await _load(photo, deadline)) {
      case _Refused(:final issue):
        return ImageAssessment(
          quality: ImageQuality.rejected,
          reasons: [issue],
        );
      case _Loaded(:final image):
        final assessment = await _checkOffThread(_offThread, image, _config);
        _checkTime(deadline);
        if (assessment.quality == ImageQuality.rejected) _decoded = null;
        return assessment;
    }
  });

  @override
  Future<List<LabelScore>> classify(
    ArtifactRef photo,
    Crop crop, {
    required Duration timeout,
  }) async {
    final labels = _labelsByCrop[crop];
    if (labels == null) {
      throw PortException(PortErrorCode.invalidArgument, 'crop not covered');
    }
    return _queued(timeout, (deadline) async {
      final TypedData tensor;
      switch (await _load(photo, deadline)) {
        case _Refused(:final issue):
          throw PortException(
            issue == ImageIssue.corrupt
                ? PortErrorCode.corrupt
                : PortErrorCode.invalidArgument,
            'photo is ${issue.wireName}',
          );
        case _Loaded(:final image):
          tensor = await _preprocessOffThread(
            _offThread,
            image,
            _manifest.input,
          );
      }
      _decoded = null;
      _checkTime(deadline);
      final raw = await _guard('inference failed', () => _engine.run(tensor));
      _checkTime(deadline);
      if (raw.length != _manifest.labels.length) {
        throw PortException(PortErrorCode.corrupt, 'output size is wrong');
      }
      return scoreLabels(raw, _manifest.output, labels);
    });
  }

  /// Waits for running calls, then releases the model.
  Future<void> close() async {
    _closed = true;
    await _queue;
    _decoded = null;
    await _guard('model not released', _engine.close);
  }

  Future<T> _queued<T>(
    Duration timeout,
    Future<T> Function(Deadline deadline) job,
  ) {
    if (_closed) {
      return Future.error(
        PortException(PortErrorCode.unavailable, 'analyzer closed'),
      );
    }
    final deadline = Deadline.after(timeout, _clock);
    final result = _queue.then(
      (_) => _guard('photo not analysed', () {
        _checkTime(deadline);
        return job(deadline);
      }),
    );
    // The queue moves on when the work ends, however the caller was answered.
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    // Answers the caller even if the work never ends.
    final expired = Completer<T>();
    final timer = _startTimer(
      timeout,
      () => expired.completeError(PortException(PortErrorCode.timeout)),
    );
    return Future.any([result, expired.future]).whenComplete(timer.cancel);
  }

  static void _checkTime(Deadline deadline) {
    if (deadline.isExpired) throw PortException(PortErrorCode.timeout);
  }

  /// Lets nothing but a [PortException] out of [work], errors included.
  static Future<T> _guard<T>(String what, Future<T> Function() work) async {
    try {
      return await work();
    } on PortException {
      rethrow;
    } catch (error) {
      throw PortException(
        PortErrorCode.unavailable,
        '$what: ${error.runtimeType}',
      );
    }
  }

  /// Reads, verifies and decodes a photo, or says why it cannot be used.
  Future<_LoadResult> _load(ArtifactRef photo, Deadline deadline) async {
    final key = (sha256: photo.sha256, mime: photo.mime, bytes: photo.bytes);
    if (_decoded case (final cached, final image) when cached == key) {
      return _Loaded(image);
    }
    _decoded = null;
    final declared = ImageLimits.checkDeclared(photo.mime, photo.bytes);
    if (declared != null) return _Refused(declared);

    final bytes = await _guard('photo not read', () => _store.read(photo));
    _checkTime(deadline);
    if (bytes.length > ImageLimits.maxBytes) {
      return const _Refused(ImageIssue.tooLarge);
    }

    final (digest, header) = await _inspectOffThread(_offThread, bytes);
    _checkTime(deadline);
    if (digest != photo.sha256 ||
        bytes.length != photo.bytes ||
        header == null ||
        header.mime != photo.mime) {
      return const _Refused(ImageIssue.corrupt);
    }
    final size = ImageLimits.checkDimensions(header.width, header.height);
    if (size != null) return _Refused(size);

    final DecodedImage image;
    try {
      image = await _decoder.decode(bytes, maxSide: ImageLimits.decodeMaxSide);
    } on ImageDecodeException {
      return const _Refused(ImageIssue.corrupt);
    }
    _checkTime(deadline);
    _decoded = (key, image);
    return _Loaded(image);
  }

  static Map<Crop, Map<int, String>> _group(
    VisionManifest manifest,
    Map<String, Crop> cropByVisualLabel,
  ) {
    final grouped = <Crop, Map<int, String>>{};
    for (final (index, label) in manifest.labels.indexed) {
      final visual = manifest.labelToVisualLabel[label];
      final crop = cropByVisualLabel[visual];
      if (visual != null && crop != null) {
        (grouped[crop] ??= {})[index] = visual;
      }
    }
    return grouped;
  }
}

typedef _PhotoKey = ({String sha256, String mime, int bytes});

sealed class _LoadResult {
  const _LoadResult();
}

final class _Loaded extends _LoadResult {
  const _Loaded(this.image);
  final DecodedImage image;
}

final class _Refused extends _LoadResult {
  const _Refused(this.issue);
  final ImageIssue issue;
}

// Top-level, so that each closure sent to another isolate holds only its own
// arguments and never the analyzer with its native handles.

Future<(String, ImageHeader?)> _inspectOffThread(
  OffThread run,
  Uint8List bytes,
) => run(() => (sha256.convert(bytes).toString(), readImageHeader(bytes)));

Future<ImageAssessment> _checkOffThread(
  OffThread run,
  DecodedImage image,
  VisionConfig config,
) => run(() => checkQuality(image, config));

Future<TypedData> _preprocessOffThread(
  OffThread run,
  DecodedImage image,
  InputSpec input,
) => run(() => preprocess(image, input));
