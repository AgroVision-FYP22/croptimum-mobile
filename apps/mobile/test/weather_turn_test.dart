import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

/// A whole weather turn through the real executor, the durable store, the
/// weather worker and the Synthesizer and Judge. Only the network is faked.
void main() {
  final now = DateTime.utc(2026, 12, 18, 12);
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('croptimum_turn_');
    path = '${dir.path}${Platform.pathSeparator}workflow.db';
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // A SQLite file can stay locked for a moment on Windows.
    }
  });

  Future<_Rig> rig({
    String ids = 'a',
    _Http? http,
    DateTime Function()? finalizerClock,
    List<ObservationSource> sensors = const [],
    TaskRunner? runner,
  }) async {
    final fakeHttp = http ?? _Http(now);
    final store = await DurableWorkflowStateStore.open(
      journal: SqliteWorkflowJournal.open(path),
      values: ValueCodecs.standard(extra: weatherValueCodecs),
      clock: () => now,
    );
    return _Rig(
      store: store,
      http: fakeHttp,
      executor: WorkflowExecutor(
        stateStore: store,
        catalogProvider: _catalog,
        placement: _Placement(),
        inputResolver: _Inputs(),
        taskRunner:
            runner ??
            WeatherForecastWorker(
              forecastSource: OpenMeteoForecastSource(
                get: fakeHttp.get,
                clock: () => now,
              ),
              observationSources: sensors,
              clock: () => now,
            ),
        identityGenerator: _Ids(ids),
        finalizer: DeterministicFinalizer(clock: finalizerClock ?? () => now),
        retryDelay: Duration.zero,
      ),
    );
  }

  /// The executor does one pass per call and says whether more is to do, so
  /// the caller repeats until the turn ends, as the simulator does.
  Future<WorkflowAdvanceReport> drive(
    _Rig r,
    WorkflowAdvanceReport first,
    StartTurnRequest request,
  ) async {
    var report = first;
    for (var i = 0; i < 10; i++) {
      if (report.status != WorkflowAdvanceStatus.progressed &&
          report.status != WorkflowAdvanceStatus.waiting) {
        break;
      }
      report = await r.executor.advance(
        _plan(revision: report.snapshot.revision),
        request.deadline,
        locale: request.locale,
      );
    }
    return report;
  }

  Future<WorkflowAdvanceReport> run(_Rig r, {String locale = 'en-LK'}) async {
    final request = _start(locale);
    return drive(r, await r.executor.start(request), request);
  }

  test('answers a weather question, in English', () async {
    final r = await rig();
    final events = <WorkflowEvent>[];
    final listening = r.store.watch('turn-1').listen(events.add);

    final report = await run(r);

    expect(report.status, WorkflowAdvanceStatus.completed);
    expect(report.outcome!.status, TurnOutcomeStatus.completed);
    expect(
      report.outcome!.finalText,
      'Forecast rain for 2026-12-19: 3.2 mm.\n'
      'Expected temperature: 23 to 30.4 °C.\n'
      'Forecast issued 2026-12-18 14:30 (local time).\n'
      'This is a forecast for the wider area, not for this exact field.',
    );
    await Future<void>.delayed(Duration.zero);
    expect(events.first.type, WorkflowEventType.turnStarted);
    expect(events.last.type, WorkflowEventType.completed);
    expect(r.http.forecastCalls, 1);
    await listening.cancel();
    await r.store.close();
  });

  test('answers in Sinhala and in Tamil', () async {
    for (final locale in ['si-LK', 'ta-LK']) {
      final r = await rig();
      final report = await run(r, locale: locale);

      expect(report.status, WorkflowAdvanceStatus.completed, reason: locale);
      expect(report.outcome!.finalText, contains('2026-12-19'));
      expect(report.outcome!.finalText, isNot(contains('Forecast')));
      await r.store.close();
      File(path).deleteSync();
    }
  });

  test('the finished turn is still there after a restart', () async {
    var r = await rig();
    final report = await run(r);
    await r.store.close();

    r = await rig();

    final snapshot = await r.store.readSnapshot('turn-1', 1);
    expect(snapshot.outcome!.finalText, report.outcome!.finalText);
    expect(
      snapshot.acceptedResults['weather']!.payload!.value,
      isA<WeatherForecast>(),
    );
    expect(await r.store.unfinishedTurns(), isEmpty);
    await r.store.close();
  });

  group('what the farmer is told about the age of the forecast', () {
    test('an older forecast says when it was issued', () async {
      final r = await rig(http: _Http(now, metaAge: const Duration(hours: 10)));

      final report = await run(r);

      expect(
        report.outcome!.finalText,
        contains('Forecast issued 2026-12-18 07:30'),
      );
      await r.store.close();
    });

    test('a forecast with no issue time says the time is unknown', () async {
      final r = await rig(http: _Http(now, metaFails: true));

      final report = await run(r);

      expect(report.status, WorkflowAdvanceStatus.completed);
      expect(report.outcome!.finalText, contains('Forecast time is unknown.'));
      await r.store.close();
    });

    test('a field sensor adds its own cited lines', () async {
      final sensor = InMemoryObservationSource()
        ..report(
          WeatherObservation(
            stationId: 'field-7',
            observedAt: now.subtract(const Duration(minutes: 5)),
            temperatureTenthsC: 281,
            humidityPercent: 74,
          ),
        );
      final r = await rig(sensors: [sensor]);

      final report = await run(r);

      expect(
        report.outcome!.finalText,
        contains('Sensor field-7: temperature 28.1 °C.'),
      );
      expect(report.outcome!.finalText, contains('Sensor reading taken'));
      await r.store.close();
    });
  });

  group('when the weather cannot be obtained', () {
    test('the task is retried, then the farmer is told plainly', () async {
      final r = await rig(http: _Http(now, forecastDown: true));

      final report = await run(r);

      expect(report.status, WorkflowAdvanceStatus.abstained);
      expect(r.http.forecastCalls, 2, reason: 'two attempts, then it stops');
      final snapshot = await r.store.readSnapshot('turn-1', 1);
      expect(snapshot.acceptedResults, isEmpty);
      expect(report.outcome!.finalText, isNull);
      expect(
        report.outcome!.safeReason,
        'Some information could not be obtained.',
      );
      await r.store.close();
    });
  });

  group('when the Judge asks for a rerun', () {
    test(
      'an expired forecast is fetched again and then the answer passes',
      () async {
        var reads = 0;
        // The finalizer reads the clock once for its deadline and once per
        // judging. Only the first judging sees a time two days ahead, when the
        // forecast has expired.
        final r = await rig(
          finalizerClock: () =>
              reads++ == 1 ? now.add(const Duration(days: 2)) : now,
        );

        final report = await run(r);

        expect(report.status, WorkflowAdvanceStatus.completed);
        expect(r.http.forecastCalls, 2, reason: 'weather ran again');
        expect(
          report.snapshot.revision,
          2,
          reason: 'a new revision was opened',
        );
        expect(report.outcome!.finalText, contains('Forecast rain'));
        await r.store.close();
      },
    );

    test('it stops after the allowed number of reruns', () async {
      final r = await rig(
        finalizerClock: () => now.add(const Duration(days: 2)),
      );

      final report = await run(r);

      expect(report.status, WorkflowAdvanceStatus.abstained);
      expect(r.http.forecastCalls, 3, reason: 'first run plus two reruns');
      expect(
        report.outcome!.safeReason,
        'The answer did not pass final verification.',
      );
      await r.store.close();
    });
  });

  group('a restart in the middle of a turn', () {
    test('the turn is recovered and finished, with a new attempt', () async {
      final hanging = _HangingRunner();
      final first = await rig(runner: hanging);
      unawaited(first.executor.start(_start('en-LK')));
      await hanging.started.future;
      await first.store.close(); // The app stops while weather is running.

      final second = await rig(ids: 'b');
      final recovered = (await second.store.unfinishedTurns()).single;
      expect(recovered.snapshot.tasks.single.state, TaskState.waiting);

      final report = await drive(
        second,
        await second.executor.advance(
          recovered.start.plan,
          recovered.start.deadline,
          locale: recovered.start.locale,
        ),
        recovered.start,
      );

      expect(report.status, WorkflowAdvanceStatus.completed);
      expect(
        report.snapshot.acceptedResults['weather']!.correlation.attempt,
        2,
      );
      expect(
        report.outcome!.finalText,
        contains('Forecast rain for 2026-12-19: 3.2 mm.'),
      );
      expect(await second.store.unfinishedTurns(), isEmpty);
      await second.store.close();
    });
  });

  test('the journal holds the whole turn, in order', () async {
    final r = await rig();
    await run(r);
    await r.store.close();

    final journal = SqliteWorkflowJournal.open(path);
    final kinds = (await journal.readAll()).map((e) => e.kind).toList();
    await journal.close();

    expect(kinds, ['start', 'claim', 'commit', 'complete']);
  });
}

// ---------------------------------------------------------------------------

final _location = GeoLocation(latitude: 7.290612, longitude: 80.633748);

StartTurnRequest _start(String locale) => StartTurnRequest(
  plan: _plan(),
  // Far ahead, so the fake clock in the tests never passes it.
  deadline: DateTime.now().add(const Duration(days: 30)),
  locale: locale,
  initialSnapshotSequence: 0,
  initialInputVersions: {
    'location': ConsumedInputVersion(
      key: 'location',
      version: 1,
      digest: 'location-1',
    ),
    'date': ConsumedInputVersion(key: 'date', version: 1, digest: 'date-1'),
  },
);

ValidatedPlan _plan({int revision = 1}) => ValidatedPlan(
  turn: ResolvedTurn(
    turnId: 'turn-1',
    revision: revision,
    mode: ExecutionMode.mobile,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local},
    permissions: const ExecutionPermissions(),
    policyVersion: 'policy-1',
  ),
  catalogVersion: 1,
  tasks: [
    ValidatedTask(
      id: 'weather',
      operationId: weatherForecastOperation,
      inputs: {
        'location': InputBinding(
          sourceKind: InputSourceKind.turnInput,
          sourceId: 'location',
          valueType: locationValueType,
        ),
        'date': InputBinding(
          sourceKind: InputSourceKind.turnInput,
          sourceId: 'date',
          valueType: dateValueType,
        ),
      },
      dependencies: const [],
      optional: false,
    ),
  ],
);

OperationCatalog _catalog(ValidatedPlan plan) => OperationCatalog(
  turnId: plan.turn.turnId,
  revision: plan.turn.revision,
  mode: plan.turn.mode,
  policyVersion: plan.turn.policyVersion,
  version: 1,
  operations: [weatherForecastSpec],
);

class _Rig {
  _Rig({required this.store, required this.http, required this.executor});

  final DurableWorkflowStateStore store;
  final _Http http;
  final WorkflowExecutor executor;
}

class _Placement implements TaskPlacementCoordinator {
  final _descriptor = weatherForecastDescriptor();

  @override
  Future<TaskPlacementDecision> place(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async => TaskPlacementDecision(
    status: PlacementStatus.selected,
    implementationId: _descriptor.implementationId,
    site: ExecutionSite.local,
  );

  @override
  Future<ImplementationDescriptor?> implementation(String id) async =>
      id == _descriptor.implementationId ? _descriptor : null;
}

class _Inputs implements TaskInputResolver {
  @override
  Future<ResolvedTaskInputs> resolve({
    required ValidatedTask task,
    required WorkflowSnapshot snapshot,
    required ImplementationDescriptor implementation,
  }) async => ResolvedTaskInputs(
    values: {
      'location': TypedValue(type: locationValueType, value: _location),
      'date': const TypedValue(type: dateValueType, value: '2026-12-19'),
    },
    reads: [
      snapshot.currentInputVersions['location']!,
      snapshot.currentInputVersions['date']!,
    ],
    digest: 'inputs-weather',
  );
}

/// Request and invocation IDs. Each executor has its own prefix, as real IDs
/// are unique: reusing one after a restart would clash with the first run.
class _Ids implements RequestIdentityGenerator {
  _Ids(this.prefix);

  final String prefix;
  int _next = 0;

  @override
  String createId() => '$prefix-${_next++}';
}

/// Never finishes, to stand in for an app that is stopped mid-task.
class _HangingRunner implements TaskRunner {
  final started = Completer<void>();

  @override
  Future<TaskOutcome> run(TaskInvocation request) {
    if (!started.isCompleted) started.complete();
    return Completer<TaskOutcome>().future;
  }
}

/// Fake network answering like the real weather service.
class _Http {
  _Http(
    this.now, {
    this.metaAge = const Duration(hours: 3),
    this.metaFails = false,
    this.forecastDown = false,
  });

  final DateTime now;
  final Duration metaAge;
  final bool metaFails;
  final bool forecastDown;
  int forecastCalls = 0;

  Future<HttpResponseData> get(Uri uri, {required Duration timeout}) async {
    if (uri.path.contains('/data/')) {
      if (metaFails) throw const SocketException('offline');
      return HttpResponseData(
        statusCode: 200,
        body: utf8.encode(
          jsonEncode({
            'last_run_availability_time':
                now.subtract(metaAge).millisecondsSinceEpoch ~/ 1000,
          }),
        ),
      );
    }
    forecastCalls++;
    if (forecastDown) throw const SocketException('offline');
    return HttpResponseData(
      statusCode: 200,
      body: utf8.encode(
        jsonEncode({
          'latitude': 7.0,
          'longitude': 80.0,
          'utc_offset_seconds': 19800,
          'daily_units': {
            'time': 'iso8601',
            'precipitation_sum': 'mm',
            'temperature_2m_max': '°C',
            'temperature_2m_min': '°C',
          },
          'daily': {
            'time': ['2026-12-19'],
            'precipitation_sum': [3.2],
            'temperature_2m_max': [30.4],
            'temperature_2m_min': [23.0],
          },
        }),
      ),
    );
  }
}
