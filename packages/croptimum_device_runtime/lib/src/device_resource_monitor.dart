import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

/// On-demand snapshots and OS notifications. Implementations do no network I/O.
abstract interface class DeviceResourceSource {
  Stream<ResourceSample> get events;

  /// Return only requested device signals. An omitted signal is unknown.
  Future<List<ResourceSample>> sample(Set<ResourceSignal> signals);
}

/// Aggregates OS observations and passively reported gateway measurements.
final class DeviceResourceMonitor implements ResourceMonitor {
  DeviceResourceMonitor(
    this._source, {
    Duration Function()? monotonicClock,
    this._notificationDelay = const Duration(milliseconds: 200),
    this._sampleTimeout = const Duration(seconds: 2),
    Set<int> batteryBoundaries = const {20, 25},
    this._onSourceError,
  }) : _clock = monotonicClock ?? _elapsedClock(),
       _batteryBoundaries = Set.unmodifiable(batteryBoundaries) {
    _subscription = _source.events.listen(_receiveEvent, onError: _reportError);
  }

  final DeviceResourceSource _source;
  final Duration Function() _clock;
  final Duration _notificationDelay;
  final Duration _sampleTimeout;
  final Set<int> _batteryBoundaries;
  final void Function(Object, StackTrace)? _onSourceError;

  final _changes = StreamController<ResourceChange>.broadcast();
  final _readings = <ResourceSignal, ResourceReading<Object>>{};
  final _inFlight = <ResourceSignal, Completer<void>>{};
  final _sampleQueue = <ResourceSignal>{};
  final _needsRefresh = <ResourceSignal>{};
  final _pending = <ResourceSignal>{};

  late final StreamSubscription<ResourceSample> _subscription;
  ResourceSnapshot _latest = ResourceSnapshot();
  Timer? _notification;
  bool _samplingScheduled = false;
  bool _closed = false;

  static Duration Function() _elapsedClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  @override
  ResourceSnapshot get latest => _latest;

  @override
  Duration get now => _clock();

  @override
  Stream<ResourceChange> get changes => _changes.stream;

  @override
  Future<ResourceSnapshot> refresh(
    Set<ResourceSignal> signals, {
    Duration maxAge = const Duration(seconds: 15),
  }) async {
    if (_closed) throw StateError('Resource monitor is closed.');

    final time = now;
    final waiting = <Future<void>>[];
    for (final signal in signals) {
      if (signal == ResourceSignal.gateway) continue;
      final existing = _inFlight[signal];
      if (existing != null) {
        waiting.add(existing.future);
        continue;
      }
      if (maxAge > Duration.zero &&
          !_needsRefresh.contains(signal) &&
          latest.reading(signal).wasSampledWithin(time, maxAge)) {
        continue;
      }
      final completion = _inFlight[signal] = Completer<void>();
      _sampleQueue.add(signal);
      waiting.add(completion.future);
    }
    if (_sampleQueue.isNotEmpty && !_samplingScheduled) {
      _samplingScheduled = true;
      scheduleMicrotask(_sampleQueued);
    }
    if (waiting.isNotEmpty) await Future.wait(waiting);
    return latest;
  }

  Future<void> _sampleQueued() async {
    _samplingScheduled = false;
    if (_closed) return;
    final requested = Set<ResourceSignal>.unmodifiable(_sampleQueue);
    _sampleQueue.clear();
    final previous = {
      for (final signal in requested) signal: _readings[signal],
    };
    Map<ResourceSignal, ResourceSample>? sampled;
    try {
      final response = await _source.sample(requested).timeout(_sampleTimeout);
      sampled = {for (final sample in response) sample.signal: sample};
    } catch (error, stack) {
      _reportError(error, stack);
    } finally {
      if (!_closed) {
        final accepted = <ResourceSample>[];
        for (final signal in requested) {
          if (!identical(previous[signal], _readings[signal])) continue;
          final sample = sampled?[signal];
          if (sampled == null ||
              signal == ResourceSignal.connectivity && sample?.value == null) {
            // Keep the last observation and retry on the next requested refresh.
            _needsRefresh.add(signal);
            continue;
          }
          final observation = sample ?? ResourceSample.unknown(signal);
          _trackCompleteness(observation);
          accepted.add(observation);
        }
        _apply(accepted);
        for (final signal in requested) {
          _inFlight.remove(signal)?.complete();
        }
      }
    }
  }

  void _receiveEvent(ResourceSample sample) {
    if (_closed || sample.signal == ResourceSignal.gateway) return;
    if (sample.signal == ResourceSignal.connectivity && sample.value == null) {
      _needsRefresh.add(sample.signal);
      return;
    }
    _trackCompleteness(sample);
    _apply([sample]);
  }

  void _trackCompleteness(ResourceSample sample) {
    final value = sample.value;
    final partial =
        value is MemoryState && value.availableBytes == null ||
        value is ConnectivityState &&
            value.connected &&
            (value.validated == null || value.metered == null);
    if (partial) {
      _needsRefresh.add(sample.signal);
    } else {
      _needsRefresh.remove(sample.signal);
    }
  }

  void _reportError(Object error, StackTrace stack) {
    if (!_closed) _onSourceError?.call(error, stack);
  }

  /// Report an already authorized request's measured outcome. Capture the
  /// snapshot's network generation before dispatch. Per-direction rates
  /// should cover time actually spent transferring data.
  void recordGatewayRequest({
    required int networkGeneration,
    required bool reachedGateway,
    Duration? roundTripTime,
    double? uploadBytesPerSecond,
    double? downloadBytesPerSecond,
  }) {
    if (_closed ||
        networkGeneration != latest.networkGeneration ||
        latest.connectivity.value?.connected != true) {
      return;
    }
    final prior = latest.gateway.value;
    final measuredRtt = roundTripTime?.inMicroseconds;
    final rtt = _smooth(
      prior?.roundTripTime?.inMicroseconds.toDouble(),
      reachedGateway ? measuredRtt?.toDouble() : null,
    );
    _apply([
      ResourceSample.gateway((
        reachable: reachedGateway,
        consecutiveFailures: reachedGateway
            ? 0
            : (prior?.consecutiveFailures ?? 0) + 1,
        roundTripTime: rtt == null ? null : Duration(microseconds: rtt.round()),
        uploadBytesPerSecond: _smooth(
          prior?.uploadBytesPerSecond,
          reachedGateway ? uploadBytesPerSecond : null,
        ),
        downloadBytesPerSecond: _smooth(
          prior?.downloadBytesPerSecond,
          reachedGateway ? downloadBytesPerSecond : null,
        ),
      )),
    ]);
  }

  double? _smooth(double? prior, double? next) {
    if (next == null || !next.isFinite || next <= 0) return prior;
    return prior == null ? next : prior * 0.75 + next * 0.25;
  }

  void _apply(List<ResourceSample> samples) {
    if (samples.isEmpty) return;
    final time = now;
    var generation = _latest.networkGeneration;
    var urgent = false;
    for (final sample in samples) {
      final before = _readings[sample.signal]?.value;
      final value = sample.value;
      _readings[sample.signal] = ResourceReading(value, time);
      if (before == value) continue;
      switch (sample.signal) {
        case ResourceSignal.memory:
          final wasLow = (before as MemoryState?)?.lowMemory;
          final isLow = (value as MemoryState?)?.lowMemory;
          if (before == null || value == null || wasLow != isLow) {
            _pending.add(sample.signal);
            urgent |= isLow == true;
          }
        case ResourceSignal.power:
          if (_powerChanged(before as PowerState?, value as PowerState?)) {
            _pending.add(sample.signal);
          }
        case ResourceSignal.thermal:
          _pending.add(sample.signal);
          urgent |=
              value is ThermalStatus &&
              value.index >= ThermalStatus.severe.index;
        case ResourceSignal.connectivity:
          final oldNetwork = before as ConnectivityState?;
          final network = value as ConnectivityState;
          final routeChanged =
              oldNetwork?.networkId != network.networkId ||
              oldNetwork?.connected != network.connected;
          if (routeChanged) {
            generation++;
            if (_readings.remove(ResourceSignal.gateway) != null) {
              _pending.add(ResourceSignal.gateway);
            }
          }
          _pending.add(sample.signal);
          urgent |=
              oldNetwork?.connected == true && !network.connected ||
              oldNetwork?.connected == true &&
                  oldNetwork?.validated != false &&
                  network.validated == false ||
              network.connected &&
                  network.metered == true &&
                  (routeChanged || oldNetwork?.metered != true);
        case ResourceSignal.storage:
          if (before == null || value == null) _pending.add(sample.signal);
        case ResourceSignal.gateway:
          final oldGateway = before as GatewayState?;
          final gateway = value as GatewayState?;
          if (oldGateway?.reachable != gateway?.reachable ||
              oldGateway?.consecutiveFailures != gateway?.consecutiveFailures) {
            _pending.add(sample.signal);
            urgent |=
                oldGateway?.reachable == true && gateway?.reachable == false;
          }
      }
    }
    _latest = ResourceSnapshot(
      sequence: _latest.sequence + 1,
      networkGeneration: generation,
      readings: _readings,
    );
    if (urgent) {
      _publish(urgent: true);
    } else if (_pending.isNotEmpty && _changes.hasListener) {
      _notification ??= Timer(_notificationDelay, _publish);
    } else {
      _pending.clear();
    }
  }

  bool _powerChanged(PowerState? previous, PowerState? current) {
    if (previous?.charging != current?.charging ||
        previous?.batterySaver != current?.batterySaver) {
      return true;
    }
    final before = previous?.batteryPercent;
    final after = current?.batteryPercent;
    if (before == null || after == null) return before != after;
    return _batteryBoundaries.any(
      (threshold) => (before <= threshold) != (after <= threshold),
    );
  }

  void _publish({bool urgent = false}) {
    _notification?.cancel();
    _notification = null;
    if (_pending.isEmpty) return;
    if (_changes.hasListener) {
      _changes.add(ResourceChange(latest, _pending, urgent: urgent));
    }
    _pending.clear();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _notification?.cancel();
    _sampleQueue.clear();
    for (final completion in _inFlight.values) {
      completion.complete();
    }
    _inFlight.clear();
    await _subscription.cancel();
    await _changes.close();
  }
}
