import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../pest/pest_finding.dart' show photoValueType, questionValueType;
import '../registration/agent_registration.dart';
import 'disease_finding.dart';
import 'disease_payload_view.dart';
import 'disease_renderer.dart';
import 'disease_services.dart';
import 'disease_task_runner.dart';

const diseaseIdentifyImplementationId = 'disease.identify.local.offline';
const diseaseLookupImplementationId = 'disease.lookup.local.offline';

/// It has no Planner label: `disease` is one line in the trained Planner's
/// list, and [diseaseLookupSpec] holds it.
final diseaseIdentifySpec = OperationSpec(
  id: diseaseIdentifyOperation,
  summary: 'Identify a plant disease from a photo of a leaf, and what to do about it.',
  inputs: const [
    InputPortSpec(
      name: 'photo',
      type: photoValueType,
      required: true,
      privacyClass: 'photo',
    ),
    InputPortSpec(name: 'crop', type: cropValueType, required: true),
    InputPortSpec(name: 'question', type: questionValueType, required: false),
  ],
  outputType: diseaseFindingValueType,
  contractVersion: 1,
);

/// The label repeats, word for word, the line the trained Planner already has
/// for this subject, so its prompt stays the one the adapter was measured with.
final diseaseLookupSpec = OperationSpec(
  id: diseaseLookupOperation,
  summary: 'Symptoms, causes, prevention and control of a plant disease named in the question.',
  inputs: const [
    InputPortSpec(name: 'question', type: questionValueType, required: true),
    InputPortSpec(name: 'crop', type: cropValueType, required: true),
  ],
  outputType: diseaseFindingValueType,
  contractVersion: 1,
  plannerLabel: const PlannerLabel(
    name: 'disease',
    description: 'spots, rot, wilting, mould or virus on plants, and fungicide',
  ),
);

/// Every operation of the disease agent.
final diseaseSpecs = List<OperationSpec>.unmodifiable([
  diseaseIdentifySpec,
  diseaseLookupSpec,
]);

const _locales = {'en-LK', 'si-LK', 'ta-LK'};

ImplementationDescriptor diseaseIdentifyDescriptor() =>
    ImplementationDescriptor(
      implementationId: diseaseIdentifyImplementationId,
      operationId: diseaseIdentifyOperation,
      site: ExecutionSite.local,
      contractVersion: 1,
      implementationVersion: diseaseImplementationVersion,
      requiredAssets: const {'disease-classifier', 'disease-knowledge-pack'},
      supportedLocales: _locales,
      privacyClasses: const {'public', 'photo'},
    );

ImplementationDescriptor diseaseLookupDescriptor() => ImplementationDescriptor(
  implementationId: diseaseLookupImplementationId,
  operationId: diseaseLookupOperation,
  site: ExecutionSite.local,
  contractVersion: 1,
  implementationVersion: diseaseImplementationVersion,
  requiredAssets: const {'disease-knowledge-pack'},
  supportedLocales: _locales,
  privacyClasses: const {'public'},
);

/// Starting estimates, not measurements: the pest agent's, which also runs one
/// photo classifier and reads one offline pack.
ImplementationCostEstimate diseaseEstimate(
  String implementationId,
  DateTime now,
) => implementationId == diseaseIdentifyImplementationId
    ? ImplementationCostEstimate(
        implementationId: implementationId,
        observedAt: now,
        estimatedLatency: const Duration(milliseconds: 800),
        conservativeLatency: const Duration(milliseconds: 2400),
        estimatedTransferBytes: 0,
        estimatedPeakMemoryBytes: 150 * 1024 * 1024,
        qualityLoss: 0,
      )
    : ImplementationCostEstimate(
        implementationId: implementationId,
        observedAt: now,
        estimatedLatency: const Duration(milliseconds: 50),
        conservativeLatency: const Duration(milliseconds: 200),
        estimatedTransferBytes: 0,
        estimatedPeakMemoryBytes: 2 * 1024 * 1024,
        qualityLoss: 0,
      );

/// The disease agent as one registration.
AgentRegistration diseaseRegistration({
  required DiseaseServices services,
  DateTime Function()? clock,
}) => AgentRegistration(
  specs: diseaseSpecs,
  descriptors: [diseaseIdentifyDescriptor(), diseaseLookupDescriptor()],
  estimate: diseaseEstimate,
  runner: DiseaseTaskRunner(services: services, clock: clock),
  codecs: const [DiseaseFindingCodec()],
  renderers: const [DiseaseFindingRenderer()],
  payloadViews: const [DiseasePayloadView()],
  roster: diseaseRoster,
  // An attached photo selects identification by itself. Words alone must not:
  // that would ask everyone who names a disease for a photo.
  keywordOperations: const {diseaseLookupOperation},
);

/// How the agent describes itself. The Sinhala and Tamil text is a draft and
/// needs review by a native speaker before release.
///
/// Keywords match inside words, so `rot` (carrot) and `rust` (trust) are left
/// out.
final diseaseRoster = <String, AgentRoster>{
  'en': AgentRoster(
    displayName: 'Disease',
    description: 'Identify a plant disease from a photo or look one up by name',
    keywords: [
      'disease',
      'blight',
      'mildew',
      'wilt',
      'fungus',
      'fungal',
      'fungicide',
      'mould',
      'mold',
      'virus',
      'canker',
      'scab',
      'anthracnose',
      'leaf spot',
      'leaf curl',
    ],
  ),
  'si': AgentRoster(
    displayName: 'රෝග',
    description: 'ඡායාරූපයකින් ශාක රෝගයක් හඳුනාගන්න හෝ නමින් සොයන්න',
    keywords: ['රෝග', 'දිලීර', 'වෛරස'],
  ),
  'ta': AgentRoster(
    displayName: 'நோய்',
    description: 'புகைப்படத்திலிருந்து தாவர நோயை அடையாளம் காணவும் அல்லது பெயரால் தேடவும்',
    keywords: ['நோய்', 'பூஞ்சை', 'வைரஸ்'],
  ),
};
