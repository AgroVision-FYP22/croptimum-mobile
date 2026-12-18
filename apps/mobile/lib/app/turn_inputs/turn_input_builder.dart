import 'package:croptimum_agents/croptimum_agents.dart'
    show photoValueType, questionValueType;
import 'package:croptimum_contracts/croptimum_contracts.dart';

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
  });

  final TurnDateReader dates;
  final TurnLocationResolver locations;
  final FieldProfileSource? profiles;

  /// [pickedDate] is `YYYY-MM-DD` from a date picker. [photoReference] is the
  /// stable reference of a photo already stored, never raw bytes.
  Future<TurnInputs> build({
    required String question,
    String? pickedDate,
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

    final crop = profile?.crop?.trim();
    if (crop != null && crop.isNotEmpty) {
      values[turnSlotCrop] = TypedValue(type: cropValueType, value: crop);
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
    );
  }

  ConsumedInputVersion _version(String key, String digest) =>
      ConsumedInputVersion(key: key, version: 1, digest: digest);

  /// A digest of the value, so a changed input is told from an unchanged one.
  String _digestOf(TypedValue value) {
    final inner = value.value;
    final text = inner is GeoLocation
        ? '${inner.latitude},${inner.longitude}'
        : '$inner';
    return canonicalDigest({'type': value.type.value, 'value': text});
  }
}
