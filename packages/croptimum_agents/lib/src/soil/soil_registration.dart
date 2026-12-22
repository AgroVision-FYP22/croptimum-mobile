import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../pest/pest_finding.dart' show questionValueType;
import '../registration/agent_registration.dart';
import 'soil_finding.dart';
import 'soil_payload_view.dart';
import 'soil_renderer.dart';
import 'soil_task_runner.dart';

const soilFertilizerImplementationId = 'soil.fertilizer.local.offline';
const soilProfileImplementationId = 'soil.profile.local.offline';
const soilTestImplementationId = 'soil.test.local.offline';
const soilGuidanceImplementationId = 'soil.guidance.local.offline';

const soilKnowledgeAsset = 'soil-knowledge-pack';
const soilMapAsset = 'soil-map-pack';

const _crop = InputPortSpec(name: 'crop', type: cropValueType, required: true);
const _optionalCrop = InputPortSpec(
  name: 'crop',
  type: cropValueType,
  required: false,
);
const _location = InputPortSpec(
  name: 'location',
  type: locationValueType,
  required: true,
  privacyClass: 'location',
);

final soilFertilizerSpec = OperationSpec(
  id: soilFertilizerOperation,
  summary: 'How much fertilizer a crop needs and when, from Department of Agriculture tables.',
  inputs: const [
    _crop,
    InputPortSpec(
      name: 'location',
      type: locationValueType,
      required: false,
      privacyClass: 'location',
    ),
    InputPortSpec(name: 'area', type: areaValueType, required: false),
    InputPortSpec(
      name: 'conditions',
      type: fertilizerConditionsValueType,
      required: false,
    ),
  ],
  outputType: soilFindingValueType,
  contractVersion: 1,
  plannerLabel: const PlannerLabel(
    name: 'soilfertilizer',
    description: 'which fertilizer to use, how much, and when to apply it',
  ),
);

final soilProfileSpec = OperationSpec(
  id: soilProfileOperation,
  summary: 'Soil type and agro-ecological zone of a place, from the soil map.',
  inputs: const [_location, _optionalCrop],
  outputType: soilFindingValueType,
  contractVersion: 1,
  plannerLabel: const PlannerLabel(
    name: 'soilprofile',
    description: 'the soil type of a place or area',
  ),
);

final soilTestSpec = OperationSpec(
  id: soilTestOperation,
  summary:
      "Explain a measured soil pH number for a crop and the lime it needs.",
  inputs: const [
    _crop,
    InputPortSpec(name: 'test', type: soilTestValueType, required: true),
  ],
  outputType: soilFindingValueType,
  contractVersion: 1,
  plannerLabel: const PlannerLabel(
    name: 'soiltest',
    description: 'how to take a soil test and what its results mean',
  ),
);

final soilGuidanceSpec = OperationSpec(
  id: soilGuidanceOperation,
  summary: 'Answer a question about soil care, such as compost, liming, organic matter or missing nutrients.',
  inputs: const [
    InputPortSpec(name: 'question', type: questionValueType, required: true),
    _optionalCrop,
  ],
  outputType: soilFindingValueType,
  contractVersion: 1,
  plannerLabel: const PlannerLabel(
    name: 'soilguidance',
    description: 'compost, soil care, acidity and signs of missing nutrients',
  ),
);

/// Every operation of the soil agent.
final soilSpecs = List<OperationSpec>.unmodifiable([
  soilFertilizerSpec,
  soilProfileSpec,
  soilTestSpec,
  soilGuidanceSpec,
]);

const _locales = {'en-LK', 'si-LK', 'ta-LK'};

ImplementationDescriptor _descriptor(
  String implementationId,
  OperationId operationId,
  Set<String> assets, {
  bool location = false,
}) => ImplementationDescriptor(
  implementationId: implementationId,
  operationId: operationId,
  site: ExecutionSite.local,
  contractVersion: 1,
  implementationVersion: soilImplementationVersion,
  requiredAssets: assets,
  supportedLocales: _locales,
  privacyClasses: {'public', if (location) 'location'},
);

List<ImplementationDescriptor> soilDescriptors() => [
  _descriptor(soilFertilizerImplementationId, soilFertilizerOperation, const {
    soilKnowledgeAsset,
    soilMapAsset,
  }, location: true),
  _descriptor(soilProfileImplementationId, soilProfileOperation, const {
    soilKnowledgeAsset,
    soilMapAsset,
  }, location: true),
  _descriptor(soilTestImplementationId, soilTestOperation, const {
    soilKnowledgeAsset,
  }),
  _descriptor(soilGuidanceImplementationId, soilGuidanceOperation, const {
    soilKnowledgeAsset,
  }),
];

/// Starting estimates, until measured values exist. Every operation is a few
/// indexed SQLite reads on the phone; guidance adds one full-text search.
ImplementationCostEstimate soilEstimate(
  String implementationId,
  DateTime now,
) => ImplementationCostEstimate(
  implementationId: implementationId,
  observedAt: now,
  estimatedLatency: const Duration(milliseconds: 30),
  conservativeLatency: const Duration(milliseconds: 200),
  estimatedTransferBytes: 0,
  estimatedPeakMemoryBytes: 2 * 1024 * 1024,
  qualityLoss: 0,
);

/// The soil agent as one registration, reading the two offline soil packs.
AgentRegistration soilRegistration({
  required SoilKnowledge knowledge,
  required SoilMap map,
  DateTime Function()? clock,
}) => AgentRegistration(
  specs: soilSpecs,
  descriptors: soilDescriptors(),
  estimate: soilEstimate,
  runner: SoilTaskRunner(knowledge: knowledge, map: map, clock: clock),
  codecs: const [
    SoilFindingCodec(),
    FieldAreaCodec(),
    FertilizerConditionsCodec(),
    SoilTestCodec(),
  ],
  renderers: const [SoilFindingRenderer()],
  payloadViews: const [SoilPayloadView()],
  roster: soilRoster,
);

/// How the agent describes itself. The Sinhala and Tamil text is a draft and
/// needs review by a native speaker before release.
final soilRoster = <String, AgentRoster>{
  'en': AgentRoster(
    displayName: 'Soil',
    description:
        'Fertilizer amounts, soil of a place, soil test pH and lime, soil '
        'questions',
    // Matched as substrings of the question, so none may sit inside a
    // common word: "ph" is in "photo", "lime" is in "climate".
    keywords: [
      'soil',
      'fertili',
      'urea',
      'tsp',
      'manure',
      'compost',
      'dolomite',
      'liming',
      'acidic',
    ],
  ),
  'si': AgentRoster(
    displayName: 'පස',
    description: 'පොහොර ප්‍රමාණ, ප්‍රදේශයේ පස, පස් පරීක්ෂණ pH සහ හුණු',
    keywords: ['පස', 'පොහොර', 'යූරියා', 'හුණු'],
  ),
  'ta': AgentRoster(
    displayName: 'மண்',
    description: 'உர அளவுகள், இடத்தின் மண், மண் பரிசோதனை pH மற்றும் சுண்ணாம்பு',
    keywords: ['மண்', 'உரம்', 'யூரியா', 'சுண்ணாம்பு'],
  ),
};
