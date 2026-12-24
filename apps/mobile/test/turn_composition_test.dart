import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_device_runtime/croptimum_device_runtime.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_mobile/app/fallback_plan.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:croptimum_mobile/app/placement_observations.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final weather = WeatherForecastWorker(
    forecastSource: OpenMeteoForecastSource(
      get: (uri, {required Duration timeout}) async =>
          throw StateError('no network in this test'),
    ),
  );
  final registrations = defaultRegistrations(
    weather: weather,
    pest: PestAgent(_Vision(), _Knowledge()),
  );

  final turn = ResolvedTurn(
    turnId: 'turn-1',
    revision: 1,
    mode: ExecutionMode.mobile,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local},
    permissions: const ExecutionPermissions(),
    policyVersion: turnPolicyVersion,
  );
  final catalog = catalogForTurn(registrations, turn);
  final kandy = GeoLocation(latitude: 7.2906, longitude: 80.6337);

  Future<TurnInputs> inputs(String question, {String? photo, bool at = true}) {
    final now = DateTime.utc(2026, 12, 18, 12);
    return TurnInputBuilder(
      dates: TurnDateReader(clock: () => now),
      locations: TurnLocationResolver(
        phone: at ? _Phone(kandy, now) : null,
        clock: () => now,
      ),
    ).build(question: question, photoReference: photo);
  }

  group('the keyword plan', () {
    Future<PlannerProposal?> plan(
      String question, {
      String locale = 'en-LK',
      String? photo,
      bool at = true,
    }) async => fallbackProposal(
      registrations: registrations,
      catalog: catalog,
      question: question,
      locale: locale,
      inputs: await inputs(question, photo: photo, at: at),
    );

    test(
      'a weather word makes a weather task bound to the turn inputs',
      () async {
        final proposal = (await plan('will it rain tomorrow'))!;

        expect(proposal.action, PlannerAction.dispatch);
        final task = proposal.tasks.single;
        expect(task.id, 't1');
        expect(task.operationId, weatherForecastOperation);
        expect(task.optional, isFalse);
        expect(task.inputs['location']!.sourceKind, InputSourceKind.turnInput);
        expect(task.inputs['location']!.sourceId, 'location');
        expect(task.inputs['date']!.sourceId, 'date');
      },
    );

    test('Sinhala and Tamil keywords are matched in their language', () async {
      for (final entry in {
        'හෙට වැස්ස': 'si-LK',
        'හෙට වැසි': 'si-LK',
        'நாளை மழை': 'ta-LK',
      }.entries) {
        final proposal = await plan(entry.key, locale: entry.value);
        expect(
          proposal!.tasks.single.operationId,
          weatherForecastOperation,
          reason: entry.key,
        );
      }
    });

    test('English words still work in a Sinhala question', () async {
      final proposal = await plan('heta rain', locale: 'si-LK');

      expect(proposal!.tasks.single.operationId, weatherForecastOperation);
    });

    test(
      'a photo adds the identification, with an absent optional input',
      () async {
        final proposal = (await plan(
          'what is this',
          photo: 'file:///p.jpg',
          at: false,
        ))!;

        final task = proposal.tasks.single;
        expect(task.operationId, pestIdentifyOperation);
        expect(task.inputs['photo']!.sourceId, 'photo');
        expect(task.inputs['question']!.sourceKind, InputSourceKind.turnInput);
      },
    );

    test('a photo and a weather word make two tasks, in order', () async {
      final proposal = (await plan(
        'what is this bug, will it rain',
        photo: 'file:///p.jpg',
      ))!;

      expect(proposal.tasks.map((t) => t.operationId), [
        weatherForecastOperation,
        pestIdentifyOperation,
      ]);
      expect(proposal.tasks.map((t) => t.id), ['t1', 't2']);
    });

    test('an operation with an input that has no source is left out', () async {
      final proposal = (await plan('pest'));

      // pest.identify needs a photo and none is attached; pest.lookup needs a
      // pest name and the message has none. Nothing is left to run.
      expect(proposal!.tasks.map((t) => t.operationId), [
        pestIdentifyOperation,
      ]);
      expect(
        proposal.tasks.single.inputs['photo']!.sourceKind,
        InputSourceKind.turnInput,
        reason: 'bound to the empty slot, so the farmer is asked for a photo',
      );
    });

    test('a pest that is named is looked up, and no photo asked for', () async {
      for (final question in ['aphids, what pest control?', 'thrips again']) {
        final proposal = (await plan(question, at: false))!;
        final task = proposal.tasks.single;
        expect(task.operationId, pestLookupOperation);
        expect(task.inputs['name']!.sourceId, 'pest_name');
      }
      final both = (await plan(
        'is this thrips',
        photo: 'file:///p.jpg',
        at: false,
      ))!;
      expect(both.tasks.map((t) => t.operationId), [
        pestIdentifyOperation,
        pestLookupOperation,
      ]);
    });

    test('no match gives no plan', () async {
      expect(await plan('hello there'), isNull);
    });

    test(
      'an empty slot is still bound, so the validator asks for it',
      () async {
        final question = 'rain tomorrow';
        final proposal = (await plan(question, at: false))!;
        final result = PlanValidator().validate(
          ValidatePlanRequest(
            proposal: proposal,
            turn: turn,
            catalog: catalog,
            inputs: (await inputs(question, at: false)).planningInputs,
          ),
        );

        expect(result.status, PlanValidationStatus.needsInput);
        expect(result.missingInputs, ['location']);
      },
    );

    test('the plan validates when every slot is filled', () async {
      final question = 'rain tomorrow';
      final result = PlanValidator().validate(
        ValidatePlanRequest(
          proposal: (await plan(question))!,
          turn: turn,
          catalog: catalog,
          inputs: (await inputs(question)).planningInputs,
        ),
      );

      expect(
        result.status,
        PlanValidationStatus.valid,
        reason: '${result.issues}',
      );
    });
  });

  group('identifiers', () {
    test('are unique, also across generators', () {
      final ids = <String>{};
      for (var g = 0; g < 3; g++) {
        final generator = RandomIdentityGenerator();
        for (var i = 0; i < 500; i++) {
          ids.add(generator.createId());
        }
      }

      expect(ids, hasLength(1500));
      expect(ids.every((id) => id.isNotEmpty), isTrue);
    });
  });

  group('the executor for a turn', () {
    test('is built from the registrations alone', () async {
      final executor = buildWorkflowExecutor(
        registrations: registrations,
        store: _NoStore(),
        inputs: await inputs('rain'),
        turn: turn,
        deadline: DateTime.now().add(const Duration(minutes: 1)),
      );

      expect(executor, isA<WorkflowExecutor>());
    });

    test('refuses two registrations that claim one operation', () async {
      expect(
        () => buildWorkflowExecutor(
          registrations: [...registrations, ...registrations],
          store: _NoStore(),
          inputs: TurnInputs(values: const {}, versions: const {}),
          turn: turn,
          deadline: DateTime.now().add(const Duration(minutes: 1)),
        ),
        throwsArgumentError,
      );
    });
  });

  group('placement observations from the resource monitor', () {
    late _Source source;
    late Duration time;
    late DeviceResourceMonitor monitor;
    final wall = DateTime.utc(2026, 12, 18, 12);

    setUp(() {
      source = _Source();
      time = const Duration(minutes: 10);
      monitor = DeviceResourceMonitor(source, monotonicClock: () => time);
    });

    tearDown(() => monitor.close());

    ResourceMonitorObservations observe({int budget = 2048}) =>
        ResourceMonitorObservations(
          monitor,
          memoryBudgetBytes: budget * 1024 * 1024,
        );

    ResourceSample memory({int? free, int? rss}) => ResourceSample.memory((
      availableBytes: free == null ? null : free * 1024 * 1024,
      thresholdBytes: 128 * 1024 * 1024,
      lowMemory: false,
      processRssBytes: rss == null ? null : rss * 1024 * 1024,
    ));

    test('reports fresh readings', () async {
      source.samples = [
        memory(free: 900, rss: 300),
        const ResourceSample.thermal(ThermalStatus.light),
        const ResourceSample.power((
          batteryPercent: 80,
          charging: true,
          batterySaver: false,
        )),
        const ResourceSample.connectivity((
          connected: true,
          networkId: 1,
          validated: true,
          metered: false,
        )),
      ];

      final seen = await observe().read(wall);

      expect(seen.availableMemoryBytes, 900 * 1024 * 1024);
      expect(seen.thermalState, ThermalState.light);
      expect(seen.batteryFraction, closeTo(0.8, 1e-9));
      expect(seen.isCharging, isTrue);
      expect(seen.networkConnected, isTrue);
      expect(seen.metered, isFalse);
      expect(seen.memoryObservedAt, wall);
    });

    test('offers no more memory than the app budget has left', () async {
      source.samples = [memory(free: 900, rss: 300)];

      final seen = await observe(budget: 512).read(wall);

      expect(seen.availableMemoryBytes, 212 * 1024 * 1024);
    });

    test('an unvalidated network is not connected', () async {
      source.samples = [
        const ResourceSample.connectivity((
          connected: true,
          networkId: 1,
          validated: false,
          metered: false,
        )),
      ];

      expect((await observe().read(wall)).networkConnected, isFalse);
    });

    test('a signal that was never read is unknown, not fine', () async {
      source.samples = const [];

      final seen = await observe().read(wall);

      expect(seen.availableMemoryBytes, 0);
      expect(seen.thermalState, ThermalState.unavailable);
      expect(seen.networkConnected, isFalse);
      expect(seen.batteryFraction, isNull);
    });

    test(
      'severe heat is reported as severe, and shutdown as critical',
      () async {
        source.samples = [const ResourceSample.thermal(ThermalStatus.severe)];
        expect((await observe().read(wall)).thermalState, ThermalState.severe);

        source.samples = [const ResourceSample.thermal(ThermalStatus.shutdown)];
        expect(
          (await observe().read(wall)).thermalState,
          ThermalState.critical,
        );
      },
    );

    test(
      'a sampling failure falls back to the last readings, if recent',
      () async {
        source.samples = [memory(free: 700)];
        await observe().read(wall);
        source.failure = Exception('sensor error');

        final seen = await observe().read(wall);

        expect(seen.availableMemoryBytes, 700 * 1024 * 1024);
      },
    );

    test('old readings are dropped as stale', () async {
      source.samples = [memory(free: 700)];
      await observe().read(wall);
      time += const Duration(minutes: 5);
      source.failure = Exception('sensor error');

      final seen = await observe().read(wall);

      expect(seen.availableMemoryBytes, 0);
    });
  });

  test('fixed observations are generous and fresh', () async {
    final now = DateTime.utc(2026, 12, 18, 12);

    final seen = await const FixedPlacementObservations().read(now);

    expect(seen.availableMemoryBytes, greaterThan(500 * 1024 * 1024));
    expect(seen.thermalState, ThermalState.nominal);
    expect(seen.memoryObservedAt, now);
    expect(seen.resources.availableMemoryBytes, seen.availableMemoryBytes);
    expect(seen.network.connected, isTrue);
  });
}

class _Source implements DeviceResourceSource {
  List<ResourceSample> samples = const [];
  Object? failure;

  @override
  Stream<ResourceSample> get events => const Stream.empty();

  @override
  Future<List<ResourceSample>> sample(Set<ResourceSignal> signals) async {
    if (failure != null) throw failure!;
    return samples.where((s) => signals.contains(s.signal)).toList();
  }
}

class _Phone implements PhoneLocationSource {
  _Phone(this.at, this.now);

  final GeoLocation at;
  final DateTime now;

  @override
  Future<PhoneFix?> lastKnown() async => PhoneFix(location: at, takenAt: now);
}

class _Vision implements PestVision {
  @override
  Future<PestVisionResult> classify(PestPhoto photo) async =>
      const PestVisionResult.rejected(PestVisionFailure.unavailable);
}

class _Knowledge implements PestKnowledge {
  @override
  Future<PestEvidence?> byClass(int classId, String question) async => null;

  @override
  Future<PestNamedEvidence> byName(String name, String question) async =>
      const PestNamedEvidence(nameFound: false);
}

/// Never used: the tests only build the executor.
class _NoStore implements WorkflowStateStore {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
