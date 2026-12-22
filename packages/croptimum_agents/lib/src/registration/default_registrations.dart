import '../pest/pest_agent.dart';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../pest/pest_registration.dart';
import '../soil/soil_registration.dart';
import '../weather/weather_forecast_worker.dart';
import '../weather/weather_registration.dart';
import 'agent_registration.dart';

/// Every agent the app offers. **This is the only list an agent is added to.**
///
/// (The Planner's model also needs a topic for it, in `plannerTopics`.)
///
/// The Planner's catalog, plan validation, placement, routing, storage, wording
/// and the Judge's checks all derive from it. The order is the order operations
/// are offered to the Planner.
List<AgentRegistration> defaultRegistrations({
  required WeatherForecastWorker weather,
  PestAgent? pest,
  SoilKnowledge? soilKnowledge,
  SoilMap? soilMap,
}) => [
  weatherRegistration(worker: weather),
  if (pest != null) pestRegistration(agent: pest),
  // The soil agent needs both packs; without either it is not offered.
  if (soilKnowledge != null && soilMap != null)
    soilRegistration(knowledge: soilKnowledge, map: soilMap),
];
