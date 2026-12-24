import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../soil/soil_support.dart';
import '../support/snapshot_support.dart';
import '../support/weather_support.dart';

/// A turn note says how an input was obtained, such as a place taken from a
/// town name. It is worded as a limitation and the Judge insists on it.
void main() {
  final synthesizer = TemplateSynthesizer();
  const judge = DeterministicJudge();

  ConsumedInputVersion note(String name) => ConsumedInputVersion(
    key: turnNoteVersionKey(name),
    version: 1,
    digest: 'note-$name',
  );

  Future<WorkflowSnapshot> withNotes(List<String> names) async => snapshotOf(
    {'t1': await weatherResult()},
    inputVersions: {
      for (final name in names) turnNoteVersionKey(name): note(name),
    },
  );

  Draft write(WorkflowSnapshot snapshot, {String locale = 'en-LK'}) =>
      synthesizer.compose(
        snapshot: snapshot,
        gaps: const [],
        locale: locale,
        now: testNow,
      );

  Verdict judgeDraft(Draft draft, WorkflowSnapshot snapshot) => judge.evaluate(
    JudgeInput(
      draft: draft,
      snapshot: snapshot,
      gaps: const [],
      now: testNow,
      language: draft.language,
    ),
  );

  test('a note is worded as a limitation in every language', () async {
    final snapshot = await withNotes(['approximate_location']);
    for (final locale in ['en-LK', 'si-LK', 'ta-LK']) {
      final draft = write(snapshot, locale: locale);
      final last = draft.claims.last;

      expect(last.kind, ClaimKind.limitation, reason: locale);
      expect(last.taskIds, ['note:approximate_location'], reason: locale);
      expect(
        draft.textOf(last),
        messageCatalogs[languageOf(locale).language]!
            .messages['note.approximate_location'],
        reason: locale,
      );
      expect(judgeDraft(draft, snapshot).decision, JudgeDecision.pass);
    }
  });

  group('the wording for an approximate place', () {
    const forecastWords = 'so this is a forecast for that area';
    const areaWords =
        'The place was taken from the town or district you named, so this may '
        'not match your exact field.';
    final versions = {
      turnNoteVersionKey('approximate_location'): note('approximate_location'),
    };
    final full = TemplateSynthesizer(
      renderers: const [WeatherFindingRenderer(), SoilFindingRenderer()],
    );
    const config = JudgeConfig(
      payloadViews: [WeatherPayloadView(), SoilPayloadView()],
    );

    Future<TaskOutcome> fertilizer(String taskId) async {
      final request = fertilizerRequest();
      final c = request.correlation;
      return soilRunner().run(
        TaskInvocation(
          correlation: TaskCorrelation(
            turnId: c.turnId,
            revision: c.revision,
            taskId: taskId,
            invocationId: c.invocationId,
            requestId: c.requestId,
            attempt: c.attempt,
            operationId: c.operationId,
            implementationId: c.implementationId,
            site: c.site,
            inputDigest: c.inputDigest,
            contractVersion: c.contractVersion,
            policyVersion: c.policyVersion,
          ),
          inputs: request.inputs,
          reads: request.reads,
          deadline: request.deadline,
          locale: request.locale,
          cancellation: request.cancellation,
        ),
      );
    }

    /// The answer, after checking that the Judge accepts it.
    Draft passed(WorkflowSnapshot snapshot, {String locale = 'en-LK'}) {
      final draft = full.compose(
        snapshot: snapshot,
        gaps: const [],
        locale: locale,
        now: testNow,
      );
      final verdict = judge.evaluate(
        JudgeInput(
          draft: draft,
          snapshot: snapshot,
          gaps: const [],
          now: testNow,
          language: draft.language,
          config: config,
        ),
      );
      expect(verdict.decision, JudgeDecision.pass, reason: '$verdict');
      return draft;
    }

    test('has no forecast in an answer about soil', () async {
      final draft = passed(
        snapshotOf({'t1': await fertilizer('t1')}, inputVersions: versions),
      );

      expect(draft.text, endsWith(areaWords));
      expect(draft.text, isNot(contains('forecast')));
      expect(draft.claims.last.taskIds, ['note:approximate_location']);
    });

    test('is the general one in every language', () async {
      final snapshot = snapshotOf({
        't1': await fertilizer('t1'),
      }, inputVersions: versions);
      for (final locale in ['en-LK', 'si-LK', 'ta-LK']) {
        final draft = passed(snapshot, locale: locale);
        expect(
          draft.textOf(draft.claims.last),
          messageCatalogs[draft.language]!.messages['note.approximate_area'],
          reason: locale,
        );
      }
    });

    test('speaks of the forecast when the answer also has one', () async {
      final draft = passed(
        snapshotOf({
          't1': await fertilizer('t1'),
          't2': await weatherResult(taskId: 't2'),
        }, inputVersions: versions),
      );

      expect(draft.text, contains(forecastWords));
      expect(draft.text, isNot(contains(areaWords)));
    });

    test('is the general one when the forecast could not be had', () async {
      final draft = passed(
        snapshotOf(
          {'t1': await fertilizer('t1')},
          tasks: [
            record('t1', TaskState.succeeded, operation: 'soil.fertilizer'),
            record('t2', TaskState.failed),
          ],
          inputVersions: versions,
        ),
      );

      expect(draft.text, contains('Weather information is not available'));
      expect(draft.text, endsWith(areaWords));
    });
  });

  test('notes follow the findings, in a fixed order', () async {
    final snapshot = await withNotes([
      'one_day_covered',
      'approximate_location',
    ]);

    final draft = write(snapshot);

    expect(draft.claims.map((c) => c.taskIds.first).toList().reversed.take(2), [
      'note:one_day_covered',
      'note:approximate_location',
    ]);
    expect(draft.text, endsWith('Ask about another day to see more.'));
  });

  test('a turn with no notes is unchanged', () async {
    final plain = write(snapshotOf({'t1': await weatherResult()}));

    expect(
      plain.claims.any((c) => c.taskIds.first.startsWith('note:')),
      isFalse,
    );
  });

  test('a note with no wording is reported as a general gap', () async {
    final snapshot = await withNotes(['not_a_known_note']);

    final draft = write(snapshot);

    expect(draft.claims.last.kind, ClaimKind.limitation);
    expect(
      draft.textOf(draft.claims.last),
      messageCatalogs['en']!.messages['gap.generic'],
    );
    expect(judgeDraft(draft, snapshot).decision, JudgeDecision.pass);
  });

  group('the Judge', () {
    test('asks for a redraft when a note is left out (COV-06)', () async {
      final snapshot = await withNotes(['approximate_location']);
      final without = write(snapshotOf({'t1': await weatherResult()}));

      final verdict = judgeDraft(without, snapshot);

      expect(verdict.decision, JudgeDecision.revise);
      expect(verdict.issues.map((i) => i.ruleId), contains('COV-06'));
      expect(verdict.issues.single.action, IssueAction.redraft);
    });

    test('is not satisfied by a note about something else', () async {
      final needed = await withNotes(['approximate_location']);
      final other = write(await withNotes(['one_day_covered']));

      expect(
        judgeDraft(other, needed).issues.map((i) => i.ruleId),
        contains('COV-06'),
      );
    });
  });

  test('the finalizer passes a note through to the answer', () async {
    final finalizer = DeterministicFinalizer(clock: () => testNow);
    final snapshot = await withNotes(['approximate_location']);

    final proposal = await finalizer.synthesizeAndJudge(
      snapshot: snapshot,
      gaps: const [],
      locale: 'en-LK',
      deadline: testNow.add(const Duration(minutes: 5)),
      cancellation: Completer<void>().future,
    );

    expect(proposal.decision, JudgeDecision.pass);
    expect(proposal.finalText, contains('not for your field'));
  });
}
