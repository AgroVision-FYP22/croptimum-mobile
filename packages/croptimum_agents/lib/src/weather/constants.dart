import 'package:croptimum_contracts/croptimum_contracts.dart';

const weatherForecastOperation = OperationId('weather.forecast');
const weatherForecastImplementationId = 'weather.forecast.local.api';
const weatherImplementationVersion = 'weather-1';
const weatherContractVersion = 1;

/// Input port names of `weather.forecast`.
const weatherLocationPort = 'location';
const weatherDatePort = 'date';

const openMeteoSourceId = 'open-meteo';
final openMeteoForecastUri = Uri.parse(
  'https://api.open-meteo.com/v1/forecast',
);

/// Open-Meteo's default blend, the same one the cloud engine uses, so both
/// systems read the same forecast. It has no single run time, so the issue time
/// is unknown. A value describes an area, not one field.
const openMeteoModel = 'best_match';

/// How far ahead the provider forecasts, in days.
const weatherHorizonDays = 15;

const weatherSourceTimeout = Duration(seconds: 10);

/// A sensor reading older than this is ignored.
const defaultMaxObservationAge = Duration(minutes: 30);

/// Largest response the HTTP helper reads.
const maxWeatherResponseBytes = 256 * 1024;

/// Evidence IDs inside one weather result.
const forecastEvidenceId = 'E1';
const observationEvidenceId = 'E2';

/// Stable gap reasons, so templates and Judge rules can match on them.
const gapForecastUnavailable = 'forecast_unavailable';
const gapRainNotReported = 'rain_not_reported';
const gapTemperatureNotReported = 'temperature_not_reported';

/// Marks evidence that describes a model grid cell rather than the exact spot.
const uncertaintyGridCell = 'grid_cell';
