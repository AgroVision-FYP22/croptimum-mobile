# Weather

`weather.forecast` takes a `location` (the phone's GPS position) and a `date` (a day in that location's own calendar) and returns a `Forecast` payload: rain and the lowest and highest temperature, in whole tenths, with evidence. It uses no language model.

## How it works

1. Check the operation, the inputs and the date (today to 15 days ahead).
2. Round the coordinates to two decimals, about a kilometre, so no exact field position leaves the phone.
3. Ask the `ForecastSource`. The default is `OpenMeteoForecastSource`: one call for the day. The time zone comes from the API (`timezone=auto`), so any place on Earth works.
4. Ask each `ObservationSource` for a fresh sensor reading (none are registered today).
5. Return `succeeded`, or `partial` with a gap, or `failed` with a reason.

A missing value stays missing. A null rain value never becomes zero, so the Judge cannot pass "no rain" when the provider gave no data.

**What the numbers mean.** The request names Open-Meteo's default blend, `best_match`, which the cloud engine also uses, so both systems read the same forecast. It gives one value per grid cell. That is weather for the area, and the evidence says so (`uncertainty: grid_cell`). Field-level readings come from sensors.

## Evidence and freshness

The forecast evidence records the provider's run time as `issuedAt` and when the phone fetched it as `retrievedAt`. They are never mixed up. `best_match` blends several models and has no single run time, so with Open-Meteo `issuedAt` is always null, the freshness is `unknown`, and the answer says the forecast time is unknown. The Judge accepts that for reporting a forecast, but `FreshnessPolicy` does not let evidence of unknown age support advice to act. A source that states its run time is current for six hours after issue, then dated.

## Failures

| Situation | Result |
|---|---|
| No network, or the service is down | `failed`, `network` or `unavailable`, retryable, gap `forecast_unavailable` |
| Timeout, or the deadline already passed | `failed`, `timeout`, retryable |
| HTTP 429 | `failed`, `rateLimited`, with the delay the provider asked for |
| Unusable response (bad units, missing day, negative rain) | `failed`, `badResult`, not retryable |
| Missing or mistyped input, bad date | `failed`, `invalidInput` |
| Past date, or beyond 15 days | `failed`, `unsupported` |
| Rain or temperature not reported | `partial`, gap `rain_not_reported` or `temperature_not_reported` |
| Cancelled | `cancelled` |

## Adding an IoT weather station

Implement `ObservationSource` and pass it to `WeatherForecastWorker(observationSources: [...])`. Nothing else changes: the payload gains an `observation`, the result gains an `observation` evidence record, and the Synthesizer and Judge already handle both.

- Report values in tenths and leave a missing value null.
- Use the sensor's measurement time, in UTC, as `observedAt`.
- Decide which station counts as near the location, and return null if none does.
- Readings older than `observationMaxAge` (30 minutes by default) are ignored.

`InMemoryObservationSource` is the reference implementation. No sensor transport (MQTT, Bluetooth, a local gateway) exists yet.

## Tests

Tests use a fake HTTP function and never touch the network. A separate test calls the real service:

```bash
cd packages/croptimum_agents
RUN_LIVE_WEATHER=1 dart test -t live
```

The service's terms of use must be checked before the app is released.
