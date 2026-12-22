import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

/// PRIVATE mapping from the dataset's neutral vocabulary to the operations the
/// Planner is offered. Do not share it with dataset authors.
///
/// The shipped specs are imported, not copied, so the evaluated catalog cannot
/// drift from the app's registrations.
enum CatalogProfile {
  /// Weather only: a phone without the Pest bundle.
  weather,

  /// Weather and Pest: a phone with the Pest bundle.
  shipped,

  /// Shipped operations plus a synthetic Soil operation that consumes a
  /// forecast. No shipped operation consumes another's output, so this is the
  /// only profile that can exercise dependencies. Report it as a controlled
  /// condition, never as the app's behaviour.
  controlledSoil,
}

final _controlledSoilSpec = OperationSpec(
  id: const OperationId('soil.assess'),
  summary: 'Assess field preparation using a forecast and the crop.',
  inputs: const [
    InputPortSpec(name: 'crop', type: ValueType('Crop'), required: true),
    InputPortSpec(name: 'forecast', type: forecastValueType, required: true),
  ],
  outputType: const ValueType('Advice'),
  contractVersion: 1,
);

List<OperationSpec> operationsFor(CatalogProfile profile) => [
  weatherForecastSpec,
  if (profile != CatalogProfile.weather) ...[pestIdentifySpec, pestLookupSpec],
  if (profile == CatalogProfile.controlledSoil) _controlledSoilSpec,
];

/// The slots of the app's `TurnInputs.slotTypes`, in the same order. The app
/// package needs Flutter, so this table is the one part that is repeated here.
const slotTypes = <String, ValueType>{
  'question': questionValueType,
  'location': locationValueType,
  'date': dateValueType,
  'crop': ValueType('Crop'),
  'photo': photoValueType,
  'area': areaValueType,
  'fertilizer_conditions': fertilizerConditionsValueType,
  'soil_test': soilTestValueType,
};

const needVocabulary = {
  'weather_outlook',
  'soil_interpretation',
  'plant_disease_identification',
  'pest_identification',
  'treatment_advice',
  'field_history_lookup',
  'general_agronomy_knowledge',
};

const contextVocabulary = {
  'crop_known',
  'crop_unknown',
  'location_known',
  'location_unknown',
  'has_photo',
  'no_photo',
  'field_known',
  'field_unknown',
};

const _presentSlotForFact = {
  'crop_known': 'crop',
  'location_known': 'location',
  'has_photo': 'photo',
};

const slotForMissingFact = {
  'crop_unknown': 'crop',
  'location_unknown': 'location',
  'no_photo': 'photo',
};

/// The app fills `question` from the text and `date` by fixed rules, with
/// today as the default, so both are present here. A question whose date the
/// app cannot read is outside this evaluation.
Set<String> presentSlots(Iterable<String> context) => {
  'question',
  'date',
  for (final fact in context) ?_presentSlotForFact[fact.split(':').first],
};

/// The operation that serves a need, or null when this catalog has none.
///
/// `pest.lookup` needs a pest name, which no slot or operation provides, so
/// the Planner can never propose it and a described pest is unsupported.
String? operationForNeed(
  String need,
  Map<String, Object?> args,
  CatalogProfile profile,
) => switch (need) {
  'weather_outlook' => weatherForecastOperation.value,
  'pest_identification'
      when profile != CatalogProfile.weather && args['source'] == 'photo' =>
    pestIdentifyOperation.value,
  'soil_interpretation' when profile == CatalogProfile.controlledSoil =>
    'soil.assess',
  _ => null,
};
