import 'dart:convert';
import 'dart:io';

import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/durable_fixtures.dart';
import 'support/weather_codecs.dart';

void main() {
  final codec = WorkflowCodec(testValueCodecs());
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('croptimum_journal_');
    path = '${dir.path}${Platform.pathSeparator}workflow.db';
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // A SQLite file can stay locked for a moment on Windows.
    }
  });

  Future<DurableWorkflowStateStore> openFile({
    DateTime Function()? clock,
    bool interrupt = true,
  }) async => openDurable(
    journal: SqliteWorkflowJournal.open(path),
    clock: clock,
    interruptRunningTasks: interrupt,
  );

  String snapshotText(WorkflowSnapshot s) => jsonEncode(codec.snapshot(s));

  test('round-trips evidence from the worker wire layer in the journal', () {
    final original = weatherResult(plan(1), reads: [turnVersions()['date']!]);
    final wireEvidence = EvidenceReference(
      id: 'provider-1',
      sourceId: 'provider',
      sourceVersion: '1',
      kind: EvidenceKind.forecast,
      locator: 'forecast-1',
      retrievedAt: original.producedAt,
      freshness: Freshness.current,
      extract: 'Rain expected.',
    );
    final result = TaskOutcome(
      correlation: original.correlation,
      status: original.status,
      payload: original.payload,
      reads: original.reads,
      evidence: [wireEvidence],
      outputDigest: original.outputDigest,
      producedAt: original.producedAt,
      implementationVersion: original.implementationVersion,
    );

    final restored = codec.readResult(codec.result(result)).evidence.single;
    expect(restored.toJson(), wireEvidence.toJson());
    expect(restored.taskId, isNull);
    expect(restored.sha256, isNull);
  });

  test('keeps cloud findings, and reads turns stored before they existed', () {
    final original = weatherResult(plan(1), reads: [turnVersions()['date']!]);
    TaskOutcome with_(List<Finding> findings, {TypedValue? payload}) =>
        TaskOutcome(
          correlation: original.correlation,
          status: original.status,
          payload: payload,
          findings: findings,
          evidence: original.evidence,
          outputDigest: original.outputDigest,
          producedAt: original.producedAt,
          implementationVersion: original.implementationVersion,
        );
    final finding = Finding(
      id: 'F1',
      kind: 'forecast',
      subject: 'Weather',
      text: 'Rain 12.3 mm.',
      condition: 'If the wind holds',
      values: [FindingValue(name: 'rain', value: '12.3 mm')],
      evidenceIds: [original.evidence.first.id],
    );

    final restored = codec.readResult(codec.result(with_([finding])));
    expect(restored.payload, isNull);
    expect(restored.findings.single.toJson(), finding.toJson());

    final before = codec.result(with_([], payload: original.payload));
    expect(before, isNot(contains('findings')));
    expect(codec.readResult(before).findings, isEmpty);
  });

  group('while running', () {
    test('behaves exactly like the plain in-memory store', () async {
      final plain = await runTurn(InMemoryWorkflowStateStore(), codec);
      final store = await openDurable(journal: InMemoryWorkflowJournal());

      final durable = await runTurn(store, codec);

      expect(durable, plain);
    });

    test('writes one journal entry per accepted command, in order', () async {
      final journal = InMemoryWorkflowJournal();
      final store = await openDurable(journal: journal);

      await runTurn(store, codec);

      final entries = await journal.readAll();
      expect(entries.map((e) => e.kind), [
        'start',
        'claim',
        'commit',
        'claim',
        'commit',
        'claim',
        'commit',
        'complete',
      ]);
      expect(entries.map((e) => e.seq), [1, 2, 3, 4, 5, 6, 7, 8]);
      for (final entry in entries) {
        expect(entry.turnId, 'turn-1');
        expect(jsonDecode(entry.request), isA<Map>());
        expect(entry.responseDigest, hasLength(64));
      }
    });

    test(
      'does not journal a read, and journals a rejection harmlessly',
      () async {
        final journal = InMemoryWorkflowJournal();
        final store = await openDurable(journal: journal);
        final p = plan(1);
        await store.start(startRequest(p));

        await store.readSnapshot('turn-1', 1);
        final stale = await store.claimTaskAttempt(
          claim(p, 'weather', sequence: 99, reads: [turnVersions()['date']!]),
        );

        expect(stale.status, isNot(ClaimTaskAttemptStatus.claimed));
        expect((await journal.readAll()).map((e) => e.kind), [
          'start',
          'claim',
        ]);
      },
    );

    test('runs overlapping calls one at a time, in arrival order', () async {
      final journal = InMemoryWorkflowJournal();
      final store = await openDurable(journal: journal);
      final p = plan(1);
      final v = turnVersions();
      await store.start(startRequest(p));

      final results = await Future.wait([
        store.claimTaskAttempt(
          claim(p, 'weather', sequence: 0, reads: [v['date']!]),
        ),
        store.claimTaskAttempt(
          claim(p, 'disease', sequence: 0, reads: [v['crop']!, v['topic']!]),
        ),
      ]);

      // Both were sent at sequence 0: the first moved it, so the second is stale.
      expect(results[0].status, ClaimTaskAttemptStatus.claimed);
      expect(results[1].status, ClaimTaskAttemptStatus.stale);
      expect((await journal.readAll()).map((e) => e.kind), [
        'start',
        'claim',
        'claim',
      ]);
      final again = await openDurable(
        journal: journal,
        interruptRunningTasks: false,
      );
      expect(
        snapshotText(await again.readSnapshot('turn-1', 1)),
        snapshotText(await store.readSnapshot('turn-1', 1)),
      );
    });
  });

  group('after a restart (a real SQLite file)', () {
    test(
      'a finished turn is exactly as it was, Sinhala text included',
      () async {
        var store = await openFile();
        await runTurn(store, codec);
        final before = snapshotText(await store.readSnapshot('turn-1', 1));
        await store.close();

        store = await openFile();

        final after = await store.readSnapshot('turn-1', 1);
        expect(snapshotText(after), before);
        expect(after.outcome!.finalText, sinhalaAnswer);
        expect(after.outcome!.status, TurnOutcomeStatus.completed);
        expect(await store.unfinishedTurns(), isEmpty);
        await store.close();
      },
    );

    test(
      'values keep their types, including the forecast and its sensor',
      () async {
        var store = await openFile();
        await runTurn(store, codec);
        await store.close();

        store = await openFile();

        final snapshot = await store.readSnapshot('turn-1', 1);
        final forecast = snapshot.acceptedResults['weather']!.payload!.value;
        expect(forecast, isA<WeatherForecast>());
        expect((forecast as WeatherForecast).rainTenthsMm, 32);
        expect(forecast.observation!.humidityPercent, 74);
        expect(
          snapshot.acceptedResults['weather']!.evidence.single.issuedAt,
          DateTime.utc(2026, 12, 18, 9),
        );
        await store.close();
      },
    );

    test('times keep their microseconds and their zone kind', () async {
      var store = await openFile();
      await store.start(startRequest(plan(1)));
      await store.close();

      store = await openFile();

      final recovered = (await store.unfinishedTurns()).single;
      expect(recovered.start.deadline, deadline);
      expect(recovered.start.deadline.isUtc, deadline.isUtc);
      expect(recovered.start.deadline.microsecond, 456);
      expect(recovered.start.locale, 'si-LK');
      await store.close();
    });

    test('a turn cut off while a task was running can be resumed', () async {
      var store = await openFile();
      final p = plan(1);
      final v = turnVersions();
      await store.start(startRequest(p));
      await store.claimTaskAttempt(
        claim(p, 'weather', sequence: 0, reads: [v['date']!]),
      );
      await store.close(); // The "crash": weather was running.

      store = await openFile();

      final recovered = (await store.unfinishedTurns()).single;
      final weather = recovered.snapshot.tasks.firstWhere(
        (t) => t.taskId == 'weather',
      );
      expect(weather.state, TaskState.waiting);
      expect(weather.attemptCount, 1);
      expect(recovered.start.plan.tasks.map((t) => t.id), [
        'weather',
        'soil',
        'disease',
      ]);

      // Work continues as new attempts.
      final retry = await store.claimTaskAttempt(
        claim(
          p,
          'weather',
          attempt: 2,
          sequence: recovered.snapshot.sequence,
          reads: [v['date']!],
        ),
      );
      expect(retry.status, ClaimTaskAttemptStatus.claimed);
      final committed = await store.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: retry.snapshotSequence,
          result: weatherResult(p, reads: [v['date']!], attempt: 2),
        ),
      );
      expect(committed.status, CommitTaskResultStatus.accepted);
      await store.close();
    });

    test('a second restart does not interrupt the same task twice', () async {
      var store = await openFile();
      final p = plan(1);
      await store.start(startRequest(p));
      await store.claimTaskAttempt(
        claim(p, 'weather', sequence: 0, reads: [turnVersions()['date']!]),
      );
      await store.close();
      store = await openFile();
      final first = snapshotText(await store.readSnapshot('turn-1', 1));
      await store.close();

      store = await openFile();

      expect(snapshotText(await store.readSnapshot('turn-1', 1)), first);
      await store.close();
    });

    test('a revision with reused results survives a restart', () async {
      var store = await openFile();
      final p1 = plan(1);
      final v = turnVersions();
      await store.start(startRequest(p1));
      final reads = [v['crop']!, v['topic']!];
      await store.claimTaskAttempt(
        claim(p1, 'disease', sequence: 0, reads: reads),
      );
      final disease = adviceResult(p1, 'disease', reads: reads);
      await store.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 1,
          result: disease,
        ),
      );
      final p2 = plan(2);
      await store.startRevision(
        StartRevisionRequest(
          nextTurn: startRequest(p2),
          expectedTurnId: 'turn-1',
          expectedPreviousRevision: 1,
          currentInputVersions: {
            ...v,
            taskOutputVersionKey('disease'): outputVersion('disease'),
          },
          affectedTaskIds: const {'weather', 'soil'},
          reusableResults: {'disease': disease},
          invalidatedResultReasons: const {'weather': 'date corrected'},
        ),
      );
      final before = snapshotText(await store.readSnapshot('turn-1', 2));
      await store.close();

      store = await openFile();

      expect(snapshotText(await store.readSnapshot('turn-1', 2)), before);
      final recovered = (await store.unfinishedTurns()).single;
      expect(recovered.snapshot.revision, 2);
      expect(recovered.start.plan.turn.revision, 2);
      await store.close();
    });

    test('the file uses write-ahead logging and records its version', () async {
      final store = await openFile();
      await store.start(startRequest(plan(1)));
      await store.close();

      final db = sqlite3.open(path);
      addTearDown(db.close);

      expect(db.select('PRAGMA journal_mode').first.values.first, 'wal');
      expect(db.select('PRAGMA user_version').first.values.first, 1);
      expect(
        db.select('SELECT count(*) c FROM workflow_command').first['c'],
        1,
      );
    });
  });

  group('a damaged journal is refused, never guessed', () {
    Future<void> tamper(String sql) async {
      final store = await openFile();
      await runTurn(store, codec);
      await store.close();
      final db = sqlite3.open(path);
      db.execute(sql);
      db.close();
    }

    Matcher failsAt(int seq) => throwsA(
      isA<WorkflowRecoveryException>().having((e) => e.seq, 'seq', seq),
    );

    test('a changed response digest', () async {
      await tamper(
        "UPDATE workflow_command SET response_digest = 'x' WHERE seq = 3",
      );

      expect(openFile(), failsAt(3));
    });

    test('a changed request, so the replay differs', () async {
      await tamper(
        "UPDATE workflow_command SET request = replace(request, 'weather', 'soil') "
        'WHERE seq = 2',
      );

      expect(openFile(), throwsA(isA<WorkflowRecoveryException>()));
    });

    test('a request that is not JSON', () async {
      await tamper("UPDATE workflow_command SET request = '{{' WHERE seq = 4");

      expect(openFile(), failsAt(4));
    });

    test('an unknown command', () async {
      await tamper("UPDATE workflow_command SET kind = 'shrug' WHERE seq = 5");

      expect(openFile(), failsAt(5));
    });

    test('a missing entry in the middle', () async {
      await tamper('DELETE FROM workflow_command WHERE seq = 3');

      expect(openFile(), throwsA(isA<WorkflowRecoveryException>()));
    });

    test('a file written by a newer version of the app', () async {
      final store = await openFile();
      await store.close();
      final db = sqlite3.open(path);
      db.execute('PRAGMA user_version = 99');
      db.close();

      expect(openFile(), throwsA(isA<WorkflowJournalException>()));
    });
  });

  group('when storage fails', () {
    test(
      'the store refuses calls until it is rebuilt from what was stored',
      () async {
        final journal = InMemoryWorkflowJournal();
        final store = await openDurable(journal: journal);
        final p = plan(1);
        await store.start(startRequest(p));
        final stored = snapshotText(await store.readSnapshot('turn-1', 1));

        journal.failNextAppend = true;
        await expectLater(
          store.claimTaskAttempt(
            claim(p, 'weather', sequence: 0, reads: [turnVersions()['date']!]),
          ),
          throwsA(isA<WorkflowJournalException>()),
        );
        await expectLater(
          store
              .readSnapshot('turn-1', 1)
              .then(
                (_) => store.cancelTurn(
                  const CancelTurnRequest(turnId: 'turn-1', revision: 1),
                ),
              ),
          throwsA(isA<WorkflowJournalException>()),
        );

        await store.recover();

        expect(snapshotText(await store.readSnapshot('turn-1', 1)), stored);
        final claimed = await store.claimTaskAttempt(
          claim(p, 'weather', sequence: 0, reads: [turnVersions()['date']!]),
        );
        expect(claimed.status, ClaimTaskAttemptStatus.claimed);
      },
    );

    test('nothing is announced for a change that was not stored', () async {
      final journal = InMemoryWorkflowJournal();
      final store = await openDurable(journal: journal);
      final p = plan(1);
      await store.start(startRequest(p));
      final events = <WorkflowEvent>[];
      final listening = store.watch('turn-1').listen(events.add);
      await Future<void>.delayed(Duration.zero);

      journal.failNextAppend = true;
      await expectLater(
        store.claimTaskAttempt(
          claim(p, 'weather', sequence: 0, reads: [turnVersions()['date']!]),
        ),
        throwsA(isA<WorkflowJournalException>()),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events.map((e) => e.type), [WorkflowEventType.turnStarted]);
      await listening.cancel();
    });

    test(
      'a value type with no codec is refused before anything changes',
      () async {
        final journal = InMemoryWorkflowJournal();
        final store = await openDurable(journal: journal);
        final p = plan(1);
        final v = turnVersions();
        await store.start(startRequest(p));
        await store.claimTaskAttempt(
          claim(p, 'disease', sequence: 0, reads: [v['crop']!, v['topic']!]),
        );
        final entries = (await journal.readAll()).length;
        final before = snapshotText(await store.readSnapshot('turn-1', 1));
        final unknown = TaskOutcome(
          correlation: correlation(p, 'disease'),
          status: TaskResultStatus.succeeded,
          payload: const TypedValue(type: ValueType('Pest'), value: 'cutworm'),
          reads: [v['crop']!, v['topic']!],
          outputDigest: 'sha256:disease',
          producedAt: DateTime.utc(2026, 12, 18),
          implementationVersion: 'test-1',
        );

        await expectLater(
          store.commitTaskResult(
            CommitTaskResultRequest(
              expectedRevision: 1,
              expectedSnapshotSequence: 1,
              result: unknown,
            ),
          ),
          throwsA(isA<UnregisteredValueTypeException>()),
        );

        expect((await journal.readAll()).length, entries);
        expect(snapshotText(await store.readSnapshot('turn-1', 1)), before);
      },
    );

    test('a registered type works once its codec is added', () async {
      final store = await openDurable(
        journal: InMemoryWorkflowJournal(),
        values: testValueCodecs(
          extra: const [TextValueCodec(ValueType('Pest'))],
        ),
      );
      final p = plan(1);
      final v = turnVersions();
      await store.start(startRequest(p));
      await store.claimTaskAttempt(
        claim(p, 'disease', sequence: 0, reads: [v['crop']!, v['topic']!]),
      );

      final committed = await store.commitTaskResult(
        CommitTaskResultRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: 1,
          result: TaskOutcome(
            correlation: correlation(p, 'disease'),
            status: TaskResultStatus.succeeded,
            payload: const TypedValue(
              type: ValueType('Pest'),
              value: 'cutworm',
            ),
            reads: [v['crop']!, v['topic']!],
            outputDigest: 'sha256:disease',
            producedAt: DateTime.utc(2026, 12, 18),
            implementationVersion: 'test-1',
          ),
        ),
      );

      expect(committed.status, CommitTaskResultStatus.accepted);
    });

    test('a value of the wrong class for its type is refused too', () async {
      final store = await openDurable(journal: InMemoryWorkflowJournal());
      final p = plan(1);
      final v = turnVersions();
      await store.start(startRequest(p));
      await store.claimTaskAttempt(
        claim(p, 'weather', sequence: 0, reads: [v['date']!]),
      );
      final bad = TaskOutcome(
        correlation: correlation(p, 'weather'),
        status: TaskResultStatus.succeeded,
        payload: const TypedValue(type: forecastValueType, value: 'sunny'),
        reads: [v['date']!],
        outputDigest: 'sha256:weather',
        producedAt: DateTime.utc(2026, 12, 18),
        implementationVersion: 'test-1',
      );

      await expectLater(
        store.commitTaskResult(
          CommitTaskResultRequest(
            expectedRevision: 1,
            expectedSnapshotSequence: 1,
            result: bad,
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('events', () {
    test('are announced in order, once each, after they are stored', () async {
      final store = await openDurable(journal: InMemoryWorkflowJournal());
      final events = <WorkflowEvent>[];
      final listening = store.watch('turn-1').listen(events.add);

      await runTurn(store, codec);
      await Future<void>.delayed(Duration.zero);

      expect(events.map((e) => e.type), [
        WorkflowEventType.turnStarted,
        WorkflowEventType.taskStateChanged, // weather claimed
        WorkflowEventType.taskStateChanged, // weather committed
        WorkflowEventType.taskStateChanged,
        WorkflowEventType.taskStateChanged,
        WorkflowEventType.taskStateChanged,
        WorkflowEventType.taskStateChanged,
        WorkflowEventType.completed,
      ]);
      final sequences = events.map((e) => e.sequence).toList();
      expect(sequences, [...sequences]..sort());
      expect(sequences.toSet().length, sequences.length);
      expect(events[2].taskId, 'weather');
      expect(events[2].taskState, TaskState.succeeded);
      expect(events.last.outcome!.finalText, sinhalaAnswer);
      await listening.cancel();
    });

    test(
      'a late listener gets the past and then the present, with no gap',
      () async {
        final store = await openDurable(journal: InMemoryWorkflowJournal());
        final p = plan(1);
        final v = turnVersions();
        await store.start(startRequest(p));
        await store.claimTaskAttempt(
          claim(p, 'weather', sequence: 0, reads: [v['date']!]),
        );
        final events = <WorkflowEvent>[];

        final listening = store.watch('turn-1').listen(events.add);
        await store.claimTaskAttempt(
          claim(p, 'disease', sequence: 1, reads: [v['crop']!, v['topic']!]),
        );
        await Future<void>.delayed(Duration.zero);

        expect(events.map((e) => e.taskId), [null, 'weather', 'disease']);
        await listening.cancel();
      },
    );

    test('resume from a position without repeating anything', () async {
      var store = await openFile();
      await runTurn(store, codec);
      await store.close();
      store = await openFile();

      final all = await store.watch('turn-1').take(8).toList();
      final rest = <WorkflowEvent>[];
      final listening = store
          .watch(
            'turn-1',
            afterRevision: all[4].revision,
            afterSequence: all[4].sequence,
          )
          .listen(rest.add);
      await Future<void>.delayed(Duration.zero);

      expect(rest.map((e) => e.sequence), all.skip(5).map((e) => e.sequence));
      await listening.cancel();
      await store.close();
    });

    test(
      'a new revision starts its sequence again without being skipped',
      () async {
        final store = await openDurable(journal: InMemoryWorkflowJournal());
        final p1 = plan(1);
        final v = turnVersions();
        await store.start(startRequest(p1));
        await store.claimTaskAttempt(
          claim(p1, 'weather', sequence: 0, reads: [v['date']!]),
        );
        final events = <WorkflowEvent>[];
        final listening = store.watch('turn-1').listen(events.add);

        await store.startRevision(
          StartRevisionRequest(
            nextTurn: startRequest(plan(2)),
            expectedTurnId: 'turn-1',
            expectedPreviousRevision: 1,
            currentInputVersions: v,
            affectedTaskIds: const {'weather', 'soil', 'disease'},
            reusableResults: const {},
            invalidatedResultReasons: const {'weather': 'new date'},
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(events.map((e) => (e.revision, e.sequence)), [
          (1, 0),
          (1, 1),
          (2, 0),
        ]);
        await listening.cancel();
      },
    );

    test('a rejected command announces nothing', () async {
      final store = await openDurable(journal: InMemoryWorkflowJournal());
      final p = plan(1);
      await store.start(startRequest(p));
      final events = <WorkflowEvent>[];
      final listening = store.watch('turn-1').listen(events.add);

      await store.claimTaskAttempt(
        claim(p, 'soil', sequence: 0, reads: [turnVersions()['crop']!]),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events.map((e) => e.type), [WorkflowEventType.turnStarted]);
      await listening.cancel();
    });
  });

  group('retention', () {
    test('removes turns that ended before a date and keeps the rest', () async {
      var now = DateTime.utc(2026, 12, 1);
      final store = await openDurable(
        journal: SqliteWorkflowJournal.inMemory(),
        clock: () => now,
      );
      await runTurn(store, codec); // turn-1 ends on 1 December.
      now = DateTime.utc(2026, 12, 10);
      final p = plan(1);
      await store.start(startRequest(p, turnId: 'turn-2'));

      final removed = await store.purgeEndedBefore(DateTime.utc(2026, 12, 5));

      expect(removed, 8);
      await expectLater(store.readSnapshot('turn-1', 1), throwsStateError);
      expect((await store.readSnapshot('turn-2', 1)).revision, 1);
      expect(
        (await store.unfinishedTurns()).single.start.plan.turn.turnId,
        'turn-2',
      );
    });

    test('keeps a turn that has not ended, however old', () async {
      final store = await openDurable(
        journal: InMemoryWorkflowJournal(),
        clock: () => DateTime.utc(2026, 1, 1),
      );
      await store.start(startRequest(plan(1)));

      expect(await store.purgeEndedBefore(DateTime.utc(2027, 1, 1)), 0);
      expect((await store.unfinishedTurns()), hasLength(1));
    });
  });

  group('codec', () {
    test('every request survives encoding and decoding unchanged', () {
      final p = plan(1);
      final v = turnVersions();
      final start = startRequest(p);
      final weather = weatherResult(p, reads: [v['date']!]);

      expect(
        codec.startTurn(codec.readStartTurn(codec.startTurn(start))),
        codec.startTurn(start),
      );
      final commit = CommitTaskResultRequest(
        expectedRevision: 1,
        expectedSnapshotSequence: 2,
        result: weather,
      );
      expect(
        codec.commit(codec.readCommit(codec.commit(commit))),
        codec.commit(commit),
      );
      final failure = RecordTaskFailureRequest(
        expectedRevision: 1,
        expectedSnapshotSequence: 3,
        correlation: correlation(p, 'weather'),
        failure: const TaskFailure(
          code: TaskFailureCode.rateLimited,
          retryable: true,
          retryAfter: Duration(seconds: 12, microseconds: 5),
          safeDetail: 'slow down',
        ),
        retryAt: DateTime.utc(2026, 12, 18, 12, 1),
      );
      expect(
        codec.recordFailure(
          codec.readRecordFailure(codec.recordFailure(failure)),
        ),
        codec.recordFailure(failure),
      );
      expect(
        codec
            .readRecordFailure(codec.recordFailure(failure))
            .failure
            .retryAfter,
        const Duration(seconds: 12, microseconds: 5),
      );
    });

    test('an equal forecast comes back equal', () {
      final p = plan(1);
      final original = weatherResult(
        p,
        reads: [turnVersions()['date']!],
        partial: true,
      );

      final back = codec.readResult(codec.result(original));

      expect(back.payload!.value, original.payload!.value);
      expect(back.evidence.single.issuedAt, original.evidence.single.issuedAt);
      expect(back.gaps, original.gaps);
    });
  });

  group('measurements', () {
    test('append and replay cost for a realistic history', () async {
      final journal = SqliteWorkflowJournal.open(path);
      var store = await openDurable(journal: journal);
      final p = plan(1);
      final v = turnVersions();
      final write = Stopwatch()..start();
      const turns = 60;
      for (var i = 0; i < turns; i++) {
        final id = 'turn-$i';
        final plan1 = startRequest(p, turnId: id);
        final snapshot = await store.start(plan1);
        final c = ClaimTaskAttemptRequest(
          expectedRevision: 1,
          expectedSnapshotSequence: snapshot.sequence,
          correlation: TaskCorrelation(
            turnId: id,
            revision: 1,
            taskId: 'weather',
            invocationId: 'i-$i',
            requestId: 'r-$i',
            attempt: 1,
            operationId: const OperationId('weather.forecast'),
            implementationId: 'local-worker',
            site: ExecutionSite.local,
            inputDigest: 'd-$i',
            contractVersion: 1,
            policyVersion: 'policy-1',
          ),
          inputs: [v['date']!],
        );
        await store.claimTaskAttempt(c);
      }
      write.stop();
      await store.close();

      final replay = Stopwatch()..start();
      store = await openDurable(
        journal: SqliteWorkflowJournal.open(path),
        interruptRunningTasks: false,
      );
      replay.stop();
      final commands = turns * 2;

      // ignore: avoid_print
      print(
        'MEASURED: $commands commands written in ${write.elapsedMilliseconds} ms '
        '(${(write.elapsedMicroseconds / commands).round()} us each); '
        'replayed in ${replay.elapsedMilliseconds} ms; '
        'file ${File(path).lengthSync()} bytes',
      );
      expect((await store.unfinishedTurns()), hasLength(turns));
      expect(write.elapsedMilliseconds, lessThan(60000));
      expect(replay.elapsedMilliseconds, lessThan(30000));
      await store.close();
    });
  });
}
