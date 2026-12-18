import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_resolver.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 18, 12);

  Future<TurnInputs> inputsFor(String question, {String? photo}) {
    return TurnInputBuilder(
      dates: TurnDateReader(clock: () => now),
      locations: TurnLocationResolver(clock: () => now),
    ).build(question: question, photoReference: photo);
  }

  WorkflowSnapshot snapshotWith(
    TurnInputs inputs, {
    Map<String, TaskResult> results = const {},
    Map<String, ConsumedInputVersion> extra = const {},
  }) => WorkflowSnapshot(
    turnId: 'turn-1',
    revision: 1,
    sequence: 1,
    tasks: const [],
    acceptedResults: results,
    currentInputVersions: {...inputs.versions, ...extra},
  );

  ValidatedTask task(String id, Map<String, InputBinding> bindings) =>
      ValidatedTask(
        id: id,
        operationId: weatherForecastOperation,
        inputs: bindings,
        dependencies: const [],
        optional: false,
      );

  InputBinding turn(String slot, ValueType type) => InputBinding(
    sourceKind: InputSourceKind.turnInput,
    sourceId: slot,
    valueType: type,
  );

  final implementation = weatherForecastDescriptor();

  Future<ResolvedTaskInputs> resolve(
    TurnInputs inputs,
    ValidatedTask t, {
    WorkflowSnapshot? over,
  }) => TurnInputResolver(inputs).resolve(
    task: t,
    snapshot: over ?? snapshotWith(inputs),
    implementation: implementation,
  );

  test('gives a task the turn inputs its bindings name', () async {
    final inputs = await inputsFor('rain in Kandy tomorrow');

    final resolved = await resolve(
      inputs,
      task('w', {
        'location': turn(turnSlotLocation, locationValueType),
        'date': turn(turnSlotDate, dateValueType),
      }),
    );

    expect(resolved.values.keys, {'location', 'date'});
    expect(resolved.values['date']!.value, '2026-12-19');
    expect(resolved.values['location']!.type, locationValueType);
  });

  test(
    'maps by binding, so a port may have a different name from its slot',
    () async {
      final inputs = await inputsFor('rain in Kandy tomorrow');

      final resolved = await resolve(
        inputs,
        task('w', {'place': turn(turnSlotLocation, locationValueType)}),
      );

      expect(resolved.values.keys, {'place'});
      expect(resolved.reads.single.key, turnSlotLocation);
    },
  );

  test('records the version it read of each input, once', () async {
    final inputs = await inputsFor('rain in Kandy tomorrow');

    final resolved = await resolve(
      inputs,
      task('w', {
        'location': turn(turnSlotLocation, locationValueType),
        'date': turn(turnSlotDate, dateValueType),
      }),
    );

    expect(resolved.reads.map((r) => r.key), ['location', 'date']);
    expect(resolved.reads.map((r) => r.digest), [
      inputs.versions['location']!.digest,
      inputs.versions['date']!.digest,
    ]);
  });

  test('does not record notes as reads', () async {
    final inputs = await inputsFor('rain in Kandy tomorrow');

    final resolved = await resolve(
      inputs,
      task('w', {'location': turn(turnSlotLocation, locationValueType)}),
    );

    expect(resolved.reads.any((r) => isTurnNoteVersionKey(r.key)), isFalse);
  });

  test('the digest is stable, and changes when an input changes', () async {
    final t = task('w', {
      'location': turn(turnSlotLocation, locationValueType),
      'date': turn(turnSlotDate, dateValueType),
    });
    final a = await resolve(await inputsFor('rain in Kandy tomorrow'), t);
    final b = await resolve(await inputsFor('rain in Kandy tomorrow'), t);
    final c = await resolve(await inputsFor('rain in Kandy on 20 Dec'), t);
    final d = await resolve(await inputsFor('rain in Galle tomorrow'), t);

    expect(a.digest, b.digest);
    expect(c.digest, isNot(a.digest));
    expect(d.digest, isNot(a.digest));
    expect(a.digest, hasLength(64));
  });

  test(
    'a different task with the same inputs has a different digest',
    () async {
      final inputs = await inputsFor('rain in Kandy tomorrow');
      final bindings = {'location': turn(turnSlotLocation, locationValueType)};

      final a = await resolve(inputs, task('a', bindings));
      final b = await resolve(inputs, task('b', bindings));

      expect(a.digest, isNot(b.digest));
    },
  );

  test(
    'an empty slot gives no value, so the executor refuses the task',
    () async {
      final inputs = await inputsFor('rain tomorrow'); // No place, no phone.

      final resolved = await resolve(
        inputs,
        task('w', {
          'location': turn(turnSlotLocation, locationValueType),
          'date': turn(turnSlotDate, dateValueType),
        }),
      );

      expect(resolved.values.keys, {'date'});
      expect(resolved.reads.map((r) => r.key), ['date']);
    },
  );

  test('an explicitly absent input gives nothing', () async {
    final inputs = await inputsFor('rain in Kandy');

    final resolved = await resolve(
      inputs,
      task('w', {
        'location': turn(turnSlotLocation, locationValueType),
        'crop': InputBinding(
          sourceKind: InputSourceKind.absentOptional,
          valueType: cropValueType,
        ),
      }),
    );

    expect(resolved.values.keys, {'location'});
  });

  test('passes on an earlier task\'s accepted result', () async {
    final inputs = await inputsFor('rain in Kandy');
    final payload = TypedValue(type: forecastValueType, value: 'forecast');
    final result = TaskResult(
      correlation: TaskCorrelation(
        turnId: 'turn-1',
        revision: 1,
        taskId: 'w',
        invocationId: 'i-1',
        requestId: 'r-1',
        attempt: 1,
        operationId: weatherForecastOperation,
        implementationId: implementation.implementationId,
        site: ExecutionSite.local,
        inputDigest: 'inputs-w',
        contractVersion: 1,
        policyVersion: 'policy-1',
      ),
      status: TaskResultStatus.succeeded,
      producedAt: now,
      implementationVersion: 'v1',
      payload: payload,
      outputDigest: 'out-1',
      reads: const [],
    );
    final outputKey = taskOutputVersionKey('w');
    final snapshot = snapshotWith(
      inputs,
      results: {'w': result},
      extra: {
        outputKey: const ConsumedInputVersion(
          key: 'task-output:w',
          version: 1,
          digest: 'out-1',
        ),
      },
    );

    final resolved = await resolve(
      inputs,
      task('s', {
        'forecast': InputBinding(
          sourceKind: InputSourceKind.taskOutput,
          sourceId: 'w',
          valueType: forecastValueType,
        ),
      }),
      over: snapshot,
    );

    expect(resolved.values['forecast'], payload);
    expect(resolved.reads.single.key, outputKey);
  });

  test('a task output that is not accepted gives no value', () async {
    final inputs = await inputsFor('rain in Kandy');

    final resolved = await resolve(
      inputs,
      task('s', {
        'forecast': InputBinding(
          sourceKind: InputSourceKind.taskOutput,
          sourceId: 'w',
          valueType: forecastValueType,
        ),
      }),
    );

    expect(resolved.values, isEmpty);
    expect(resolved.reads, isEmpty);
  });

  test('a photo reference reaches the task as a value', () async {
    final inputs = await inputsFor('what is this', photo: 'file:///p/1.jpg');

    final resolved = await resolve(
      inputs,
      task('p', {'photo': turn(turnSlotPhoto, photoValueType)}),
    );

    expect(resolved.values['photo']!.value, 'file:///p/1.jpg');
  });
}
