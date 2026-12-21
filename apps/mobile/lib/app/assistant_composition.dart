import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../features/pest/android_pest_services.dart';
import 'assistant_turn.dart';
import 'placement_observations.dart';
import 'soil_packs.dart';
import 'turn_composition.dart';
import 'turn_inputs/geolocator_phone_location.dart';
import 'turn_inputs/turn_date_reader.dart';
import 'turn_inputs/turn_input_builder.dart';
import 'turn_inputs/turn_location.dart';

/// The agents the app registers. This is the one place an agent is added to
/// the running app; see `docs/guides/adding-an-agent.md`.
///
/// Pest analysis is registered only when the device has its model and
/// knowledge pack ([pestAvailable]). Without them the agent is simply not
/// there, so a photo question is not left waiting for it. The soil agent
/// likewise needs both offline soil packs ([soilPacks]).
List<AgentRegistration> appRegistrations({
  required AndroidPestServices pestServices,
  required bool pestAvailable,
  SoilPacks? soilPacks,
  HttpGet? httpGet,
}) {
  final get = httpGet ?? DartIoHttpClient().get;
  return defaultRegistrations(
    weather: WeatherForecastWorker(
      forecastSource: OpenMeteoForecastSource(get: get),
    ),
    pest: pestAvailable ? PestAgent(pestServices, pestServices) : null,
    soilKnowledge: soilPacks?.knowledge,
    soilMap: soilPacks?.map,
  );
}

/// Builds the assistant for the running app: the durable store in the app's
/// documents folder, the phone's location and the device's resource monitor.
///
/// There is no on-device language model in this build, so planning uses the
/// keyword plan. Pass [AssistantTurnService.inference] when one exists.
Future<AssistantTurnService> createAssistantService({
  ResourceMonitor? monitor,
  AndroidPestServices pestServices = const AndroidPestServices(),
  DateTime Function()? clock,
}) async {
  final directory = await getApplicationDocumentsDirectory();
  final soil = await openSoilPacks(directory.path);
  if (soil.outcome == SoilPacksOutcome.unusable) {
    // Left out rather than read; the reason holds no user content.
    debugPrint('Soil packs not used: ${soil.reason}');
  }
  final registrations = appRegistrations(
    pestServices: pestServices,
    pestAvailable: await pestServices.available(),
    soilPacks: soil.packs,
  );
  final store = await openWorkflowStore(
    path: '${directory.path}${Platform.pathSeparator}croptimum_workflow.db',
    registrations: registrations,
    clock: clock,
  );
  await abandonUnfinishedTurns(store);
  return AssistantTurnService(
    registrations: registrations,
    store: store,
    inputBuilder: TurnInputBuilder(
      dates: TurnDateReader(clock: clock),
      locations: TurnLocationResolver(
        phone: const GeolocatorPhoneLocation(),
        clock: clock,
      ),
    ),
    observations: monitor == null
        ? const FixedPlacementObservations()
        : ResourceMonitorObservations(monitor),
    clock: clock,
  );
}
