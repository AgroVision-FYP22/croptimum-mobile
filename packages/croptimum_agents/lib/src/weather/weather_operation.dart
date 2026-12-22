import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';

/// The operation the Planner and plan validation see.
///
/// The location comes from the phone's GPS. The date is a day in that
/// location's own calendar.
final weatherForecastSpec = OperationSpec(
  id: weatherForecastOperation,
  summary: 'Forecast rain and temperature for a place and a day.',
  inputs: const [
    InputPortSpec(
      name: weatherLocationPort,
      type: locationValueType,
      required: true,
      privacyClass: 'location',
    ),
    InputPortSpec(name: weatherDatePort, type: dateValueType, required: true),
  ],
  outputType: forecastValueType,
  contractVersion: weatherContractVersion,
  plannerLabel: const PlannerLabel(
    name: 'weather',
    description:
        'rain, heat, wind, seasons, and what to do on the farm given the '
        'weather',
  ),
);

/// Every operation of the weather agent.
final weatherSpecs = List<OperationSpec>.unmodifiable([weatherForecastSpec]);

/// The implementation Placement chooses among. It runs on the phone and needs
/// the network for its forecast source, so it carries the `location` privacy
/// class.
ImplementationDescriptor weatherForecastDescriptor({
  Set<String> supportedLocales = const {'en-LK', 'si-LK', 'ta-LK'},
}) => ImplementationDescriptor(
  implementationId: weatherForecastImplementationId,
  operationId: weatherForecastOperation,
  site: ExecutionSite.local,
  contractVersion: weatherContractVersion,
  implementationVersion: weatherImplementationVersion,
  supportedLocales: supportedLocales,
  privacyClasses: const {'public', 'location'},
);
