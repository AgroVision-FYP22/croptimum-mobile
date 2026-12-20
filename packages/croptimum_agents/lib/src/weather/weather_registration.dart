import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../judge/payload_view.dart';
import '../registration/agent_registration.dart';
import '../synthesis/weather_renderer.dart';
import 'weather_codecs.dart';
import 'weather_forecast_worker.dart';
import 'weather_operation.dart';

/// The weather agent as one registration: its operation, implementation,
/// starting cost, runner, storage codecs, wording and Judge view.
AgentRegistration weatherRegistration({
  required WeatherForecastWorker worker,
}) => AgentRegistration(
  specs: [weatherForecastSpec],
  descriptors: [weatherForecastDescriptor()],
  estimate: weatherEstimate,
  runner: worker,
  codecs: weatherValueCodecs,
  renderers: const [WeatherFindingRenderer()],
  payloadViews: const [WeatherPayloadView()],
  roster: weatherRoster,
);

/// A starting estimate, until measured values exist: about a second for one
/// web call, a few kilobytes on the wire, and little memory.
ImplementationCostEstimate weatherEstimate(
  String implementationId,
  DateTime now,
) => ImplementationCostEstimate(
  implementationId: implementationId,
  observedAt: now,
  estimatedLatency: const Duration(seconds: 1),
  conservativeLatency: const Duration(seconds: 3),
  estimatedTransferBytes: 5 * 1024,
  estimatedPeakMemoryBytes: 8 * 1024 * 1024,
  qualityLoss: 0,
);

/// How the agent describes itself. The Sinhala and Tamil text is a draft and
/// needs review by a native speaker before release.
final weatherRoster = <String, AgentRoster>{
  'en': AgentRoster(
    displayName: 'Weather',
    description: 'Rain and temperature forecast for a place and a day',
    keywords: ['rain', 'weather', 'temperature', 'forecast'],
  ),
  'si': AgentRoster(
    displayName: 'කාලගුණය',
    description: 'ස්ථානයක් සහ දිනයක් සඳහා වැසි සහ උෂ්ණත්ව අනාවැකිය',
    keywords: ['වැසි', 'වැස්ස', 'කාලගුණ', 'උෂ්ණත්ව', 'අනාවැකි'],
  ),
  'ta': AgentRoster(
    displayName: 'வானிலை',
    description:
        'ஒரு இடம் மற்றும் நாளுக்கான மழை மற்றும் வெப்பநிலை முன்னறிவிப்பு',
    keywords: ['மழை', 'வானிலை', 'வெப்பநிலை', 'முன்னறிவிப்பு'],
  ),
};
