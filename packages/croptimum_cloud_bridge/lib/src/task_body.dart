import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'photo_metadata.dart';
import 'task_failure.dart';

/// Reads the photo behind a reference held on the phone, or null when it is
/// gone.
typedef PhotoLoader = Future<Uint8List?> Function(String reference);

const photoInputType = ValueType('Photo');

/// The gateway's limits.
const _maxPhotoBytes = 5 * 1024 * 1024;
const _maxPhotos = 2;

/// One task in wire form, with its photos already stripped, so that it can be
/// written again with another deadline without reading them twice.
class TaskBody {
  TaskBody._(this.correlation, this._inputs, this._photos, this._locale);

  final Correlation correlation;
  final Map<String, TaskInput> _inputs;
  final List<({ArtifactRef ref, Uint8List bytes})> _photos;
  final String _locale;

  /// Turns the phone's typed values into wire inputs. Throws [CloudFailure]
  /// for a value that cannot be sent.
  static Future<TaskBody> prepare(
    TaskInvocation task,
    Map<String, ValueCodec> codecs,
    PhotoLoader? loadPhoto,
  ) async {
    final inputs = <String, TaskInput>{};
    final photos = <({ArtifactRef ref, Uint8List bytes})>[];
    for (final MapEntry(key: port, value: input) in task.inputs.entries) {
      if (input.type == photoInputType) {
        if (photos.length == _maxPhotos) throw _invalid('Too many photos.');
        final photo = await _photo(input.value, loadPhoto);
        final ref = ArtifactRef(
          // Never the phone's reference, which may be a file path.
          id: 'photo-${photos.length + 1}',
          sha256: bytesDigest(photo.bytes),
          mime: photo.mime,
          bytes: photo.bytes.length,
        );
        photos.add((ref: ref, bytes: photo.bytes));
        inputs[port] = ArtifactInput(ref);
      } else {
        inputs[port] = wireInput(input, codecs);
      }
    }
    final correlation = task.correlation;
    try {
      return TaskBody._(
        Correlation(
          turnId: correlation.turnId,
          revision: correlation.revision,
          taskId: correlation.taskId,
          attempt: correlation.attempt,
          requestId: correlation.requestId,
          op: correlation.operationId.value,
          site: ExecutionSite.cloud,
          implId: correlation.implementationId,
        ),
        inputs,
        photos,
        task.locale,
      );
    } on ArgumentError {
      throw _invalid('The task cannot be written for the cloud.');
    }
  }

  static Future<CleanPhoto> _photo(Object reference, PhotoLoader? load) async {
    if (reference is! String || load == null) {
      throw _invalid('The photo cannot be read.');
    }
    final CleanPhoto photo;
    try {
      final bytes = await load(reference);
      if (bytes == null) throw _invalid('The photo cannot be read.');
      photo = stripPhotoMetadata(bytes);
    } on Exception {
      throw _invalid('The photo cannot be read.');
    }
    if (photo.bytes.length > _maxPhotoBytes) {
      throw _invalid('The photo is too large.');
    }
    return photo;
  }

  /// [input] as the wire writes anything but a photo. A location is rounded.
  static TaskInput wireInput(TypedValue input, Map<String, ValueCodec> codecs) {
    var value = input.value;
    // About a kilometre: enough for advice, not enough to find the field.
    if (value is GeoLocation) value = value.rounded();
    try {
      if (value is String) return TextInput(value);
      final json = codecs[input.type.value]?.encode(value);
      if (json is! Map<String, Object?>) {
        throw _invalid('An input has no wire form.');
      }
      return PayloadInput(EncodedPayload(input.type.value, json));
    } on ArgumentError {
      throw _invalid('An input is not valid.');
    }
  }

  static CloudFailure _invalid(String detail) =>
      CloudFailure(TaskFailureCode.invalidInput, detail);

  /// The body and its content type: JSON, or multipart when there are photos.
  ({String contentType, Uint8List bytes}) encode(DateTime deadlineAt) {
    final Uint8List json;
    try {
      json = utf8.encode(
        jsonEncode(
          TaskRequest(
            correlation: correlation,
            inputs: _inputs,
            deadlineAt: deadlineAt.toUtc(),
            locale: _locale,
          ).toJson(),
        ),
      );
    } on ArgumentError {
      throw _invalid('The task cannot be written for the cloud.');
    }
    if (_photos.isEmpty) return (contentType: 'application/json', bytes: json);

    // Derived from the content, so that a resend is the same bytes.
    final boundary = 'croptimum-${_photos.first.ref.sha256.substring(0, 32)}';
    final out = BytesBuilder();
    void text(String value) => out.add(utf8.encode(value));
    text(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="request"\r\n\r\n',
    );
    out.add(json);
    for (final (:ref, :bytes) in _photos) {
      text(
        '\r\n--$boundary\r\n'
        'Content-Disposition: form-data; name="${ref.id}"; '
        'filename="${ref.id}"\r\n'
        'Content-Type: ${ref.mime}\r\n\r\n',
      );
      out.add(bytes);
    }
    text('\r\n--$boundary--\r\n');
    return (
      contentType: 'multipart/form-data; boundary=$boundary',
      bytes: out.takeBytes(),
    );
  }
}

/// A payload already in its wire form.
class EncodedPayload implements TaskPayload {
  EncodedPayload(this.payloadType, this._json);

  @override
  final String payloadType;
  final Map<String, Object?> _json;

  @override
  Map<String, Object?> toJson() => _json;
}
