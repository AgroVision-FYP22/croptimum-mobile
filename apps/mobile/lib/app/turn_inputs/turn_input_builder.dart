import 'package:croptimum_agents/croptimum_agents.dart'
    show photoValueType, questionValueType;
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'area_reader.dart';
import 'conditions_reader.dart';
import 'crop_reader.dart';
import 'input_reading.dart';
import 'pest_reader.dart';
import 'soil_test_reader.dart';
import 'turn_date_reader.dart';
import 'turn_inputs.dart';
import 'turn_location.dart';

/// Builds the inputs of a turn from what the farmer typed and picked, the
/// saved field and the phone. No language model is involved.
class TurnInputBuilder {
  TurnInputBuilder({
    required this.dates,
    required this.locations,
    this.profiles,
    this.soil,
    this.cropNames = const [],
  });

  final TurnDateReader dates;
  final TurnLocationResolver locations;
  final FieldProfileSource? profiles;

  /// Where the crop names come from. Without it, [cropNames] are used.
  final SoilKnowledge? soil;

  /// Crop names for an app without the soil pack. With neither, no crop is
  /// read from the message.
  final List<SoilCropName> cropNames;
  CropReader? _cropReader;

  /// [pickedDate] is `YYYY-MM-DD` from a date picker. [pickedCrop] is a crop
  /// given with the question, and is used instead of one read from it. [photoReference] is the
  /// stable reference of a photo already stored, never raw bytes.
  Future<TurnInputs> build({
    required String question,
    String? pickedDate,
    String? pickedCrop,
    String? photoReference,
  }) async {
    final values = <String, TypedValue>{};
    final notes = <String>[];
    final text = question.trim();

    if (text.isNotEmpty) {
      values[turnSlotQuestion] = TypedValue(
        type: questionValueType,
        value: text,
      );
    }

    final profile = await profiles?.current();

    final reading = await locations.resolve(text, profile: profile);
    LocationFound? location;
    LocationProblem? locationProblem;
    switch (reading) {
      case LocationFound():
        location = reading;
        values[turnSlotLocation] = TypedValue(
          type: locationValueType,
          value: reading.location,
        );
        if (reading.isApproximate) notes.add(noteApproximateLocation);
      case LocationMissing(:final problem):
        locationProblem = problem;
    }

    final dateReading = dates.read(text, picked: pickedDate);
    DateRead? date;
    DateProblem? dateProblem;
    switch (dateReading) {
      case DateRead():
        date = dateReading;
        values[turnSlotDate] = TypedValue(
          type: dateValueType,
          value: dateReading.date,
        );
        if (dateReading.onlyOneDayCovered) notes.add(noteOneDayCovered);
      case DateNeedsClarification(:final problem):
        dateProblem = problem;
    }

    final pest = readPestName(text);
    // "Chilli thrips on my onions" is about onions.
    final named = await _readCrop(text, pestSpans: pestSpansIn(text));
    final readings = <String, InputReading<Object>>{
      turnSlotCrop: named,
      turnSlotArea: readArea(text),
      turnSlotConditions: readConditions(
        text,
        cropIsNotRice: named.value != null && !_isRice(named.value!),
      ),
      turnSlotSoilTest: readSoilTest(text),
      turnSlotPestName: pest,
    }..removeWhere((_, r) => r.value == null && r.notes.isEmpty);
    for (final MapEntry(key: slot, value: reading) in readings.entries) {
      final value = reading.value;
      if (value == null) continue;
      values[slot] = TypedValue(
        type: TurnInputs.slotTypes[slot]!,
        value: value,
      );
    }

    // The saved crop is used only when the message says nothing about one. An
    // unclear crop is asked for, not replaced by a crop it may contradict.
    final saved = profile?.crop?.trim();
    if (!readings.containsKey(turnSlotCrop) &&
        saved != null &&
        saved.isNotEmpty) {
      values[turnSlotCrop] = TypedValue(type: cropValueType, value: saved);
    }

    final picked = pickedCrop?.trim();
    if (picked != null && picked.isNotEmpty) {
      values[turnSlotCrop] = TypedValue(type: cropValueType, value: picked);
      readings.remove(turnSlotCrop);
    }

    final photo = photoReference?.trim();
    if (photo != null && photo.isNotEmpty) {
      values[turnSlotPhoto] = TypedValue(type: photoValueType, value: photo);
    }

    return TurnInputs(
      values: values,
      versions: {
        for (final entry in values.entries)
          entry.key: _version(entry.key, _digestOf(entry.value)),
        for (final name in notes)
          turnNoteVersionKey(name): _version(
            turnNoteVersionKey(name),
            canonicalDigest({'note': name}),
          ),
      },
      date: date,
      location: location,
      dateProblem: dateProblem,
      locationProblem: locationProblem,
      readings: readings,
    );
  }

  static bool _isRice(String crop) => const {'paddy', 'rice'}.contains(crop);

  /// The crop the message names. The names are read from the pack once.
  Future<InputReading<String>> _readCrop(
    String text, {
    required List<SourceSpan> pestSpans,
  }) async {
    final source = soil;
    if (text.isEmpty) return InputReading.none();
    try {
      final reader = _cropReader ??= CropReader(
        source == null ? cropNames : await source.cropNames(),
      );
      return reader.read(text, pestSpans: pestSpans);
    } on PortException {
      // A question about the weather must still be answered. The soil agent
      // reads the same pack and reports the failure itself.
      return InputReading.none({ReaderNote.cropNamesUnavailable});
    }
  }

  ConsumedInputVersion _version(String key, String digest) =>
      ConsumedInputVersion(key: key, version: 1, digest: digest);

  /// A digest of the value, so a changed input is told from an unchanged one.
  String _digestOf(TypedValue value) {
    final inner = value.value;
    final Object canonical = switch (inner) {
      GeoLocation() => '${inner.latitude},${inner.longitude}',
      FieldArea() => inner.toCanonical(),
      FertilizerConditions() => inner.toCanonical(),
      SoilTestValues() => inner.toCanonical(),
      _ => '$inner',
    };
    return canonicalDigest({'type': value.type.value, 'value': canonical});
  }
}
