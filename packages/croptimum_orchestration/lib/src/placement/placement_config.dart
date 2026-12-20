import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'mode/mode_config.dart';
import 'sensitive_data.dart';

/// How fresh the evidence for a live-data operation must be.
final class FreshnessConfig {
  /// Creates a validated limit.
  FreshnessConfig({
    required this.maxAgeHours,
    required this.cachedAllowedWithFlag,
  }) {
    if (!(maxAgeHours > 0 && maxAgeHours.isFinite)) {
      throw ArgumentError('maxAgeHours must be a positive number');
    }
  }

  /// Oldest evidence that counts as fresh, in hours.
  final double maxAgeHours;

  /// Whether older, cached data may still answer if the result is flagged.
  final bool cachedAllowedWithFlag;

  /// [maxAgeHours] as a duration.
  Duration get maxAge => Duration(
    microseconds: (maxAgeHours * Duration.microsecondsPerHour).round(),
  );
}

/// What placement knows about one operation, apart from its measured costs.
final class OperationConfig {
  /// Creates a validated record.
  OperationConfig({
    required this.criticality,
    required this.qualityFloor,
    required Set<SensitiveData> sensitiveInputs,
    this.freshness,
  }) : sensitiveInputs = Set.unmodifiable(sensitiveInputs) {
    if (!(criticality >= 0 && criticality <= 1)) {
      throw ArgumentError('criticality must be between 0 and 1');
    }
    if (!(qualityFloor >= 0 && qualityFloor <= 1)) {
      throw ArgumentError('qualityFloor must be between 0 and 1');
    }
  }

  /// How much a quality loss matters, from 0 to 1.
  final double criticality;

  /// Lowest acceptable result quality, from 0 to 1.
  final double qualityFloor;

  /// Kinds of user data a cloud run of this operation would receive.
  final Set<SensitiveData> sensitiveInputs;

  /// Evidence freshness, for operations that need live data.
  final FreshnessConfig? freshness;
}

/// The versioned placement configuration shared by the app and the simulator
/// (methodology B6).
///
/// The loader is strict: unknown keys, missing fields, wrong types and values
/// out of range throw [DecodeException] with the JSON path of the problem.
final class PlacementConfig {
  PlacementConfig._({
    required this.configVersion,
    required this.maxTasks,
    required this.searchTimeLimitMs,
    required this.gatewayConfigured,
    required this.batteryCritical,
    required this.thermalGate,
    required this.memoryMargin,
    required this.rttLimitMs,
    required this.failureLimit,
    required this.coverageMin,
    required this.staticLowBatteryLevel,
    required Map<String, OperationConfig> operations,
  }) : operations = Map.unmodifiable(operations);

  /// The only supported file version.
  static const int supportedVersion = 1;

  static final RegExp _operationPattern = RegExp(r'^[a-z]+\.[a-z_]+$');

  /// Parses the text of a config file.
  static PlacementConfig parse(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (e) {
      throw DecodeException(r'$', 'not valid JSON: ${e.message}');
    }
    return fromJson(json);
  }

  /// Decodes a config found at [path].
  static PlacementConfig fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final version = r.requireInt(
      'configVersion',
      min: supportedVersion,
      max: supportedVersion,
    );
    final maxTasks = r.requireInt('maxTasks', min: 1, max: 10);
    final searchTimeLimitMs = r.requireInt('searchTimeLimitMs', min: 1);
    final gatewayConfigured = r.requireBool('gatewayConfigured');
    final limits = r.requireObject(
      'limits',
      (l) => (
        batteryCritical: l.requireDouble('batteryCritical', min: 0, max: 1),
        thermalGate: l.requireEnum('thermalGate', ThermalLevel.fromWire),
        memoryMargin: l.requireDouble('memoryMargin', min: 0),
        rttLimitMs: l.requireDouble('rttLimitMs', min: 0),
        failureLimit: l.requireDouble('failureLimit', min: 0, max: 1),
        coverageMin: l.requireDouble('coverageMin', min: 0, max: 1),
      ),
    );
    final lowBattery = r.requireObject(
      'staticRules',
      (s) => s.requireDouble('lowBatteryLevel', min: 0, max: 1),
    );
    final operations = r.requireMap(
      'operations',
      _decodeOperation,
      keyPattern: _operationPattern,
    );
    r.done();
    return PlacementConfig._(
      configVersion: version,
      maxTasks: maxTasks,
      searchTimeLimitMs: searchTimeLimitMs,
      gatewayConfigured: gatewayConfigured,
      batteryCritical: limits.batteryCritical,
      thermalGate: limits.thermalGate,
      memoryMargin: limits.memoryMargin,
      rttLimitMs: limits.rttLimitMs,
      failureLimit: limits.failureLimit,
      coverageMin: limits.coverageMin,
      staticLowBatteryLevel: lowBattery,
      operations: operations,
    );
  }

  static OperationConfig _decodeOperation(Object? json, String path) {
    final r = JsonReader(json, path);
    final inputs = r.requireList(
      'sensitiveInputs',
      (item, itemPath) =>
          SensitiveData.fromWire(JsonReader.asString(item, itemPath), itemPath),
      maxItems: SensitiveData.values.length,
    );
    if (inputs.toSet().length != inputs.length) {
      r.fail('sensitiveInputs', 'duplicate value');
    }
    final value = OperationConfig(
      criticality: r.requireDouble('criticality', min: 0, max: 1),
      qualityFloor: r.requireDouble('qualityFloor', min: 0, max: 1),
      sensitiveInputs: inputs.toSet(),
      freshness: r.optionalObject(
        'freshness',
        (f) => FreshnessConfig(
          maxAgeHours: f.requireDouble('maxAgeHours', min: 0.000001),
          cachedAllowedWithFlag: f.requireBool('cachedAllowedWithFlag'),
        ),
      ),
    );
    r.done();
    return value;
  }

  /// Version of the file this was read from; written to every decision record.
  final int configVersion;

  /// Most tasks a plan may have. Plan validation enforces it; the search reads it.
  final int maxTasks;

  /// Time the search may take before a greedy fallback, in milliseconds.
  final int searchTimeLimitMs;

  /// Whether a Cloud Gateway is configured; false until phase 2.
  final bool gatewayConfigured;

  /// Battery level at or below which local work stops unless charging.
  final double batteryCritical;

  /// Heat level at which local model work stops.
  final ThermalLevel thermalGate;

  /// Share of a model's peak memory that must stay free on top of it.
  final double memoryMargin;

  /// Slowest round-trip time that still allows the cloud, in milliseconds.
  final double rttLimitMs;

  /// Highest recent failure rate that still allows the cloud.
  final double failureLimit;

  /// Share of likely operations that need a ready local implementation.
  final double coverageMin;

  /// Battery level below which Static Rules prefers the cloud.
  final double staticLowBatteryLevel;

  /// Per-operation settings, by operation name.
  final Map<String, OperationConfig> operations;

  /// The settings of [op]; throws [ArgumentError] if the file has none, since an
  /// operation without them could leak data or skip a freshness check.
  OperationConfig operation(String op) =>
      operations[op] ??
      (throw ArgumentError('the placement config has no operation $op'));

  /// The Mode Resolver's limits, derived from this file so that the resolver,
  /// the profile builder and placement share one source.
  ///
  /// Operations whose evidence may be answered from flagged cached data are
  /// the dated live-data ops; operations that receive the field location are
  /// the location ops.
  late final ModeConfig modeConfig = ModeConfig(
    batteryCritical: batteryCritical,
    thermalGate: thermalGate,
    memoryMargin: memoryMargin,
    rttLimitMs: rttLimitMs,
    failureLimit: failureLimit,
    coverageMin: coverageMin,
    gatewayConfigured: gatewayConfigured,
    datedLiveDataOps: {
      for (final MapEntry(:key, :value) in operations.entries)
        if (value.freshness?.cachedAllowedWithFlag ?? false) key,
    },
    locationOps: {
      for (final MapEntry(:key, :value) in operations.entries)
        if (value.sensitiveInputs.contains(SensitiveData.location)) key,
    },
  );
}
