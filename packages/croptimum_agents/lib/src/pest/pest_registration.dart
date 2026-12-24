import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../registration/agent_registration.dart';
import 'pest_agent.dart';
import 'pest_finding.dart';
import 'pest_payload_view.dart';
import 'pest_renderer.dart';
import 'pest_task_runner.dart';

const pestIdentifyImplementationId = 'pest.identify.local.offline';
const pestLookupImplementationId = 'pest.lookup.local.offline';

final pestIdentifySpec = OperationSpec(
  id: pestIdentifyOperation,
  summary: 'Identify an insect or other pest on a crop or in storage from a photo, and what to do about it.',
  inputs: const [
    InputPortSpec(
      name: 'photo',
      type: photoValueType,
      required: true,
      privacyClass: 'photo',
    ),
    InputPortSpec(name: 'question', type: questionValueType, required: false),
  ],
  outputType: pestFindingValueType,
  contractVersion: 1,
  plannerLabel: const PlannerLabel(
    name: 'pest',
    description:
        'insects, worms, mites, snails and rats that damage plants or '
        'stored crops',
  ),
);

final pestLookupSpec = OperationSpec(
  id: pestLookupOperation,
  summary: 'What to do about a pest whose name is known.',
  inputs: const [
    InputPortSpec(name: 'name', type: pestNameValueType, required: true),
    InputPortSpec(name: 'question', type: questionValueType, required: false),
  ],
  outputType: pestFindingValueType,
  contractVersion: 1,
);

/// Every operation of the pest agent. `pest.lookup` has no Planner label: the
/// adapter that reads labels was trained without it, and the whole-plan Planner
/// reads the operations themselves.
final pestSpecs = List<OperationSpec>.unmodifiable([
  pestIdentifySpec,
  pestLookupSpec,
]);

const _locales = {'en-LK', 'si-LK', 'ta-LK'};

ImplementationDescriptor pestIdentifyDescriptor() => ImplementationDescriptor(
  implementationId: pestIdentifyImplementationId,
  operationId: pestIdentifyOperation,
  site: ExecutionSite.local,
  contractVersion: 1,
  implementationVersion: pestImplementationVersion,
  requiredAssets: const {'pest-classifier', 'pest-knowledge-pack'},
  supportedLocales: _locales,
  privacyClasses: const {'public', 'photo'},
);

ImplementationDescriptor pestLookupDescriptor() => ImplementationDescriptor(
  implementationId: pestLookupImplementationId,
  operationId: pestLookupOperation,
  site: ExecutionSite.local,
  contractVersion: 1,
  implementationVersion: pestImplementationVersion,
  requiredAssets: const {'pest-knowledge-pack'},
  supportedLocales: _locales,
  privacyClasses: const {'public'},
);

/// Starting estimates, until measured values exist. Identification runs the
/// photo classifier on the phone; lookup reads the offline pack.
ImplementationCostEstimate pestEstimate(
  String implementationId,
  DateTime now,
) => implementationId == pestIdentifyImplementationId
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

/// The pest agent as one registration. [agent] is the existing [PestAgent],
/// unchanged; [PestTaskRunner] converts its results.
AgentRegistration pestRegistration({
  required PestAgent agent,
  DateTime Function()? clock,
}) => AgentRegistration(
  specs: pestSpecs,
  descriptors: [pestIdentifyDescriptor(), pestLookupDescriptor()],
  estimate: pestEstimate,
  runner: PestTaskRunner(agent: agent, clock: clock),
  codecs: const [PestFindingCodec()],
  renderers: const [PestFindingRenderer()],
  payloadViews: const [PestPayloadView()],
  roster: pestRoster,
);

/// How the agent describes itself. The Sinhala and Tamil text is a draft and
/// needs review by a native speaker before release.
final pestRoster = <String, AgentRoster>{
  'en': AgentRoster(
    displayName: 'Pest',
    description: 'Identify a pest from a photo or look one up by name',
    keywords: ['pest', 'insect', 'bug', 'worm', 'aphid', 'photo'],
  ),
  'si': AgentRoster(
    displayName: 'පළිබෝධ',
    description: 'ඡායාරූපයකින් පළිබෝධකයෙකු හඳුනාගන්න හෝ නමින් සොයන්න',
    keywords: ['පළිබෝධ', 'කෘමි', 'පණුවා', 'ඡායාරූප'],
  ),
  'ta': AgentRoster(
    displayName: 'பூச்சி',
    description:
        'புகைப்படத்திலிருந்து பூச்சியை அடையாளம் காணவும் அல்லது பெயரால் தேடவும்',
    keywords: ['பூச்சி', 'புழு', 'புகைப்படம்'],
  ),
};
