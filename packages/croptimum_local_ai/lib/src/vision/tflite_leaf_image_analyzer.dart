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

/// The on-device `LeafImageAnalyzer`. Calls are served one at a time.
///
/// A call that times out keeps its place until the work it started ends, so two
/// inferences never overlap.
final class TfliteLeafImageAnalyzer implements LeafImageAnalyzer {
  /// [cropByVisualLabel] comes from the knowledge pack and says which crop each
  /// visual label belongs to.
  TfliteLeafImageAnalyzer({
    required VisionManifest manifest,
    required Map<String, Crop> cropByVisualLabel,
    required this._store,
    required this._decoder,
    required this._engine,
    VisionConfig? config,
  }) : _manifest = manifest,
       _labelsByCrop = _group(manifest, cropByVisualLabel),
       _config = config ?? VisionConfig();

  final VisionManifest _manifest;

  /// Per crop, output index to visual label.
  final Map<Crop, Map<int, String>> _labelsByCrop;
  final ArtifactStore _store;
  final ImageDecoder _decoder;
  final InferenceEngine _engine;
  final VisionConfig _config;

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
  }) => _queued(timeout, (checkTime) async {
    switch (await _load(photo, checkTime)) {
      case _Refused(:final issue):
        return ImageAssessment(
          quality: ImageQuality.rejected,
          reasons: [issue],
        );
      case _Loaded(:final image):
        final assessment = await _checkOffThread(image, _config);
        checkTime();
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
    return _queued(timeout, (checkTime) async {
      final TypedData tensor;
      switch (await _load(photo, checkTime)) {
        case _Refused(:final issue):
          throw PortException(
            issue == ImageIssue.corrupt
                ? PortErrorCode.corrupt
                : PortErrorCode.invalidArgument,
            'photo is ${issue.wireName}',
          );
        case _Loaded(:final image):
          tensor = await _preprocessOffThread(image, _manifest.input);
      }
      _decoded = null;
      checkTime();
      final raw = await _infer(tensor);
      checkTime();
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
    await _engine.close();
  }

  Future<T> _queued<T>(
    Duration timeout,
    Future<T> Function(void Function() checkTime) job,
  ) {
    if (_closed) {
      return Future.error(
        PortException(PortErrorCode.unavailable, 'analyzer closed'),
      );
    }
    final watch = Stopwatch()..start();
    void checkTime() {
      if (watch.elapsed >= timeout) throw PortException(PortErrorCode.timeout);
    }

    final result = _queue.then((_) {
      checkTime();
      return job(checkTime);
    });
    // The queue moves on when the work ends, however the caller was answered.
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result.timeout(
      timeout,
      onTimeout: () => throw PortException(PortErrorCode.timeout),
    );
  }

  /// Reads, verifies and decodes a photo, or says why it cannot be used.
  Future<_LoadResult> _load(
    ArtifactRef photo,
    void Function() checkTime,
  ) async {
    final key = (sha256: photo.sha256, mime: photo.mime, bytes: photo.bytes);
    if (_decoded case (final cached, final image) when cached == key) {
      return _Loaded(image);
    }
    _decoded = null;
    final declared = ImageLimits.checkDeclared(photo.mime, photo.bytes);
    if (declared != null) return _Refused(declared);

    final Uint8List bytes;
    try {
      bytes = await _store.read(photo);
    } on PortException {
      rethrow;
    } catch (error) {
      throw PortException(
        PortErrorCode.unavailable,
        'photo not read: ${error.runtimeType}',
      );
    }
    checkTime();
    if (bytes.length > ImageLimits.maxBytes) {
      return const _Refused(ImageIssue.tooLarge);
    }

    final (digest, header) = await _inspectOffThread(bytes);
    checkTime();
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
    checkTime();
    _decoded = (key, image);
    return _Loaded(image);
  }

  Future<List<double>> _infer(TypedData tensor) async {
    try {
      return await _engine.run(tensor);
    } on PortException {
      rethrow;
    } catch (error) {
      throw PortException(
        PortErrorCode.unavailable,
        'inference failed: ${error.runtimeType}',
      );
    }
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

Future<(String, ImageHeader?)> _inspectOffThread(Uint8List bytes) =>
    Isolate.run(
      () => (sha256.convert(bytes).toString(), readImageHeader(bytes)),
    );

Future<ImageAssessment> _checkOffThread(
  DecodedImage image,
  VisionConfig config,
) => Isolate.run(() => checkQuality(image, config));

Future<TypedData> _preprocessOffThread(DecodedImage image, InputSpec input) =>
    Isolate.run(() => preprocess(image, input));
