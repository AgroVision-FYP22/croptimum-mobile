import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/draft_support.dart';
import '../support/snapshot_support.dart';
import '../support/weather_support.dart';

void main() {
  late TaskOutcome result;
  late WorkflowSnapshot snapshot;

  setUp(() async {
    result = await weatherResult();
    snapshot = snapshotOf({'t1': result});
  });

  Future<FinalizationProposal> finalize(
    WorkflowFinalizer finalizer, {
    WorkflowSnapshot? over,
    String locale = 'en-LK',
    List<SettledGap> gaps = const [],
    DateTime? deadline,
  }) => finalizer.synthesizeAndJudge(
    snapshot: over ?? snapshot,
    gaps: gaps,
    locale: locale,
    deadline: deadline ?? testNow.add(const Duration(seconds: 30)),
    cancellation: Completer<void>().future,
  );

  DeterministicFinalizer at({
    DateTime? now,
    TemplateSynthesizer? synthesizer,
  }) => DeterministicFinalizer(
    clock: () => now ?? testNow,
    synthesizer: synthesizer,
  );

  test('passes a sound answer with its text', () async {
    final proposal = await finalize(at());

    expect(proposal.decision, JudgeDecision.pass);
    expect(
      proposal.finalText,
      contains('Forecast rain for 2026-12-19: 3.2 mm.'),
    );
    expect(proposal.safeReason, isNull);
  });

  test('answers in the requested language', () async {
    final sinhala = await finalize(at(), locale: 'si-LK');
    final tamil = await finalize(at(), locale: 'ta-LK');

    expect(sinhala.decision, JudgeDecision.pass);
    expect(
      sinhala.finalText,
      isNot(await finalize(at()).then((p) => p.finalText)),
    );
    expect(tamil.decision, JudgeDecision.pass);
    expect(tamil.finalText, contains('2026-12-19'));
  });

  test('several full results fit in one answer', () async {
    final proposal = await finalize(
      at(),
      over: snapshotOf({
        for (var i = 1; i <= 4; i++) 't$i': await weatherResult(taskId: 't$i'),
      }),
    );

    expect(proposal.decision, JudgeDecision.pass);
    expect('Forecast rain'.allMatches(proposal.finalText!), hasLength(4));
    expect(proposal.finalText!.split('\n').length, greaterThan(12));
  });

  test('works through the executor port', () async {
    final WorkflowFinalizer port = at();

    expect((await finalize(port)).decision, JudgeDecision.pass);
  });

  group('when the data is not usable', () {
    test(
      'an expired forecast asks the executor to run weather again',
      () async {
        final proposal = await finalize(
          at(now: DateTime.utc(2026, 12, 20)),
          deadline: DateTime.utc(2026, 12, 20, 0, 5),
        );

        expect(proposal.decision, JudgeDecision.revise);
        expect(proposal.taskIdsToRevise, {'t1'});
      },
    );

    test('a failed weather task gives a plain refusal that says why', () async {
      final over = snapshotOf(
        const {},
        tasks: [record('t1', TaskState.failed)],
      );

      final proposal = await finalize(
        at(),
        over: over,
        gaps: const [SettledGap(taskId: 't1', reason: 'failed')],
      );

      expect(proposal.decision, JudgeDecision.abstain);
      expect(
        proposal.safeReason,
        'Weather information is not available right now.',
      );
    });

    test('the refusal is worded in the requested language', () async {
      final over = snapshotOf(
        const {},
        tasks: [record('t1', TaskState.failed)],
      );

      final proposal = await finalize(at(), over: over, locale: 'ta-LK');

      expect(proposal.decision, JudgeDecision.abstain);
      expect(
        proposal.safeReason,
        messageCatalogs['ta']!.messages['weather.unavailable'],
      );
    });

    test('one failed task does not hide the one that worked', () async {
      final over = snapshotOf(
        {'t1': result},
        tasks: [
          record('t1', TaskState.succeeded),
          record('t2', TaskState.failed, operation: 'soil.assess'),
        ],
      );

      final proposal = await finalize(
        at(),
        over: over,
        gaps: const [SettledGap(taskId: 't2', reason: 'failed')],
      );

      expect(proposal.decision, JudgeDecision.pass);
      expect(proposal.finalText, contains('Forecast rain'));
      expect(
        proposal.finalText,
        contains('Some information could not be obtained.'),
      );
    });

    test('a passed deadline never produces an answer', () async {
      final proposal = await finalize(at(), deadline: testNow);

      expect(proposal.decision, JudgeDecision.abstain);
      expect(proposal.safeReason, isNotEmpty);
    });
  });

  group('a faulty draft', () {
    test('is written again once, at the new time, and then passes', () async {
      final synthesizer = _FlakySynthesizer(failTimes: 1);

      final proposal = await finalize(at(synthesizer: synthesizer));

      expect(proposal.decision, JudgeDecision.pass);
      expect(synthesizer.calls, 2);
    });

    test(
      'that stays faulty is refused, after exactly one new attempt',
      () async {
        final synthesizer = _FlakySynthesizer(failTimes: 5);

        final proposal = await finalize(at(synthesizer: synthesizer));

        expect(proposal.decision, JudgeDecision.abstain);
        expect(
          proposal.safeReason,
          'The answer could not be verified, so it is not shown.',
        );
        expect(synthesizer.calls, 2);
      },
    );
  });

  test('asking the user for something is explained as such', () async {
    final judge = DeterministicJudge(rules: [_AskRule()]);
    final finalizer = DeterministicFinalizer(
      clock: () => testNow,
      judge: judge,
    );

    final proposal = await finalize(finalizer);

    expect(proposal.decision, JudgeDecision.abstain);
    expect(proposal.safeReason, 'More information is needed to answer this.');
  });
}

/// A synthesizer whose first [failTimes] drafts change a number.
class _FlakySynthesizer extends TemplateSynthesizer {
  _FlakySynthesizer({required this.failTimes});

  final int failTimes;
  int calls = 0;

  @override
  Draft compose({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime now,
  }) {
    final good = super.compose(
      snapshot: snapshot,
      gaps: gaps,
      locale: locale,
      now: now,
    );
    calls++;
    if (calls > failTimes) return good;
    return changeClaims(good, {
      0: (c) => copyClaim(
        c,
        values: [
          BoundValue(
            taskId: c.values.single.taskId,
            field: c.values.single.field,
            value: c.values.single.value + 1,
            unit: c.values.single.unit,
            evidenceId: c.values.single.evidenceId,
            evidenceVersion: c.values.single.evidenceVersion,
          ),
        ],
      ),
    });
  }
}

class _AskRule implements JudgeRule {
  @override
  String get id => 'TST-02';

  @override
  JudgeStage get stage => JudgeStage.coverage;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) => [
    Issue(
      ruleId: id,
      code: IssueCode.missing,
      target: const IssueTarget.input('date'),
      action: IssueAction.ask,
    ),
  ];
}
