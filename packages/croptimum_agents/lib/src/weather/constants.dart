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

/// The forecast model is pinned so that its run time can be looked up. The
/// default blended model has no single run time. ECMWF IFS at 0.25 degrees is
/// roughly 25 km per grid cell: area weather, not field weather.
const openMeteoModel = 'ecmwf_ifs025';
final openMeteoMetaUri = Uri.parse(
  'https://api.open-meteo.com/data/$openMeteoModel/static/meta.json',
);

/// How far ahead the provider forecasts, in days.
const weatherHorizonDays = 15;

const weatherSourceTimeout = Duration(seconds: 10);
const weatherMetaTimeout = Duration(seconds: 5);
const weatherMetaCacheAge = Duration(minutes: 10);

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
