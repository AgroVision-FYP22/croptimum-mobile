import 'package:croptimum_agents/croptimum_agents.dart'
    show pestNameValueType, photoValueType, questionValueType;
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'input_reading.dart';
import 'named_places.dart';
import 'turn_date_reader.dart';
import 'turn_location.dart';

/// Names of the inputs a turn can carry. They are the slots the Planner sees.
const turnSlotQuestion = 'question';
const turnSlotLocation = 'location';
const turnSlotDate = 'date';
const turnSlotCrop = 'crop';
const turnSlotPhoto = 'photo';
const turnSlotArea = 'area';
const turnSlotConditions = 'fertilizer_conditions';
const turnSlotSoilTest = 'soil_test';
const turnSlotPestName = 'pest_name';

// `cropValueType` comes from croptimum_contracts, shared with the soil agent.

/// Notes about how an input was obtained. See [turnNoteVersionKey].
const noteApproximateLocation = 'approximate_location';
const noteOneDayCovered = 'one_day_covered';

/// Everything known about one turn before planning: the values, which slots
/// are filled, and why a missing one is missing.
class TurnInputs {
  TurnInputs({
    required Map<String, TypedValue> values,
    required Map<String, ConsumedInputVersion> versions,
    this.date,
    this.location,
    this.dateProblem,
    this.locationProblem,
    Map<String, InputReading<Object>> readings = const {},
  }) : values = Map.unmodifiable(values),
       versions = Map.unmodifiable(versions),
       readings = Map.unmodifiable(readings);

  /// The filled slots, by name.
  final Map<String, TypedValue> values;

  /// A version record for each filled slot and each note. Passed to the
  /// executor as the turn's initial input versions.
  final Map<String, ConsumedInputVersion> versions;

  final DateRead? date;
  final LocationFound? location;
  final DateProblem? dateProblem;
  final LocationProblem? locationProblem;

  /// What the message readers found, by slot: the words each value came from,
  /// and why a value was refused. A slot with nothing to read is left out.
  ///
  /// The words are shown to the Planner; the reasons are for logs and tests.
  /// They are not turn notes: every turn note is stated in the answer, and a
  /// refused area does not belong in a forecast.
  final Map<String, InputReading<Object>> readings;

  /// What the Planner is shown: every slot, and whether it is filled, then any
  /// value added by [adding].
  List<PlanningInput> get planningInputs => [
    for (final slot in slotTypes.entries)
      PlanningInput(
        name: slot.key,
        type: slot.value,
        present: values.containsKey(slot.key),
        sourceText: _words(slot.key),
      ),
    for (final MapEntry(key: name, value: value) in values.entries)
      if (!slotTypes.containsKey(name))
        PlanningInput(name: name, type: value.type, present: true),
  ];

  /// A copy with more values under new names, such as the question a cloud
  /// plan gives one of its tasks.
  TurnInputs adding(Map<String, TypedValue> extra) => TurnInputs(
    values: {...values, ...extra},
    versions: {
      ...versions,
      for (final MapEntry(key: name, value: value) in extra.entries)
        name: ConsumedInputVersion(
          key: name,
          version: 1,
          digest: canonicalDigest({
            'type': value.type.value,
            'value': '${value.value}',
          }),
        ),
    },
    date: date,
    location: location,
    dateProblem: dateProblem,
    locationProblem: locationProblem,
    readings: readings,
  );

  /// The farmer's words for a value, as the whole-plan Planner was trained to
  /// see them: the first ones read, only the number of a pH, and no place
  /// among the conditions, because the location already shows it.
  String? _words(String slot) {
    if (slot == turnSlotLocation) return location?.placeWords;
    if (slot == turnSlotDate) return _latin(date?.words);
    final reading = readings[slot];
    if (reading?.value == null) return null;
    final texts = reading!.spans.map((span) => span.text);
    if (slot == turnSlotConditions) {
      return texts.where((text) => !_isPlace(text)).firstOrNull;
    }
    final text = texts.first;
    return slot == turnSlotSoilTest
        ? RegExp(r'\d+(?:\.\d+)?').firstMatch(text)?.group(0)
        : text;
  }

  /// The adapter knows English only, so a Sinhala or Tamil day is shown as a
  /// day without words, like a Sinhala or Tamil place.
  static String? _latin(String? words) =>
      words == null || RegExp(r'^[\x20-\x7e]+$').hasMatch(words) ? words : null;

  static bool _isPlace(String text) => namedPlacesIn(text).isNotEmpty;

  bool has(String slot) => values.containsKey(slot);

  /// The notes recorded for this turn, by name.
  Set<String> get notes => {
    for (final key in versions.keys)
      if (isTurnNoteVersionKey(key)) turnNoteName(key),
  };

  /// The type of each slot.
  static const slotTypes = <String, ValueType>{
    turnSlotQuestion: questionValueType,
    turnSlotLocation: locationValueType,
    turnSlotDate: dateValueType,
    turnSlotCrop: cropValueType,
    turnSlotPhoto: photoValueType,
    turnSlotArea: areaValueType,
    turnSlotConditions: fertilizerConditionsValueType,
    turnSlotSoilTest: soilTestValueType,
    turnSlotPestName: pestNameValueType,
  };
}
