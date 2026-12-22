import 'package:croptimum_agents/croptimum_agents.dart'
    show photoValueType, questionValueType;
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'input_reading.dart';
import 'message_text.dart';
import 'sri_lanka_places.dart';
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

  /// What the Planner is shown: every slot, and whether it is filled.
  List<PlanningInput> get planningInputs => [
    for (final slot in slotTypes.entries)
      PlanningInput(
        name: slot.key,
        type: slot.value,
        present: values.containsKey(slot.key),
        sourceText: _words(slot.key),
      ),
  ];

  /// The farmer's words for a value, as the whole-plan Planner was trained to
  /// see them: the first ones read, only the number of a pH, and no district
  /// among the conditions, because the location already shows it.
  String? _words(String slot) {
    if (slot == turnSlotLocation) return _placeWords;
    final reading = readings[slot];
    if (reading?.value == null) return null;
    final texts = reading!.spans.map((span) => span.text);
    if (slot == turnSlotConditions) {
      return texts.where((text) => !_isDistrict(text)).firstOrNull;
    }
    final text = texts.first;
    return slot == turnSlotSoilTest
        ? RegExp(r'\d+(?:\.\d+)?').firstMatch(text)?.group(0)
        : text;
  }

  static bool _isDistrict(String text) => sriLankaDistrictPlaces.any(
    (place) => place.english.any((name) => wholeWords(name).hasMatch(text)),
  );

  /// The named district as the farmer wrote it. Null when the place was not
  /// named, or was written in another script than its identifier.
  String? get _placeWords {
    final id = location?.placeName;
    final question = values[turnSlotQuestion]?.value;
    if (id == null || question is! String) return null;
    final name = id.split(RegExp(r'[\s_-]+')).map(RegExp.escape);
    return RegExp(
      '\\b${name.join(r'[\s_-]+')}\\b',
      caseSensitive: false,
    ).firstMatch(question)?[0];
  }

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
  };
}
