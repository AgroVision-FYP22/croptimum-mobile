import '../pest/pest_agent.dart';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../pest/pest_registration.dart';
import '../soil/soil_registration.dart';
import '../weather/weather_forecast_worker.dart';
import '../weather/weather_operation.dart';
import '../weather/weather_registration.dart';
import 'agent_registration.dart';

/// Every agent the app declares. **This is the only list an agent is added to.**
///
/// An agent's [specs] are always listed; its [registration] is null while
/// something it needs, such as a data pack, is not installed.
///
/// (Today's untrained Planner mode also needs a topic, in `plannerTopics`.)
List<({List<OperationSpec> specs, AgentRegistration? registration})> _agents({
  WeatherForecastWorker? weather,
  PestAgent? pest,
  SoilKnowledge? soilKnowledge,
  SoilMap? soilMap,
}) => [
  (
    specs: weatherSpecs,
    registration: weather == null ? null : weatherRegistration(worker: weather),
  ),
  (
    specs: pestSpecs,
    registration: pest == null ? null : pestRegistration(agent: pest),
  ),
  // The soil agent needs both packs; without either it is not offered.
  (
    specs: soilSpecs,
    registration: soilKnowledge == null || soilMap == null
        ? null
        : soilRegistration(knowledge: soilKnowledge, map: soilMap),
  ),
];

/// Every agent the app can run now.
///
/// The turn's catalog, plan validation, placement, routing, storage, wording
/// and the Judge's checks all derive from it. The order is the order operations
/// are offered to the Planner.
List<AgentRegistration> defaultRegistrations({
  required WeatherForecastWorker weather,
  PestAgent? pest,
  SoilKnowledge? soilKnowledge,
  SoilMap? soilMap,
}) => [
  for (final agent in _agents(
    weather: weather,
    pest: pest,
    soilKnowledge: soilKnowledge,
    soilMap: soilMap,
  ))
    ?agent.registration,
];

/// Every operation the app declares, whether or not its agent can run now, so
/// a missing pack never changes the Planner's prompt.
final declaredOperations = List<OperationSpec>.unmodifiable([
  for (final agent in _agents()) ...agent.specs,
]);
