import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/draft_support.dart';
import '../support/snapshot_support.dart';
import '../support/weather_support.dart';

void main() {
  const judge = DeterministicJudge();
  final synthesizer = TemplateSynthesizer();

  late TaskOutcome result;
  late WorkflowSnapshot snapshot;
  late Draft draft;

  // A stated run time, so the freshness rules have a time to check. The app's
  // own forecasts have none; tests below cover that case.
  setUp(() async {
    result = await weatherResult(runAge: const Duration(hours: 3));
    snapshot = snapshotOf({'t1': result});
    draft = synthesizer.compose(
      snapshot: snapshot,
      gaps: const [],
      locale: 'en-LK',
      now: testNow,
    );
  });

  Verdict judgeDraft(
    Draft toJudge, {
    WorkflowSnapshot? over,
    DateTime? now,
    List<SettledGap> gaps = const [],
    String language = 'en',
    DeterministicJudge? using,
    JudgeConfig config = const JudgeConfig(),
  }) => (using ?? judge).evaluate(
    JudgeInput(
      draft: toJudge,
      snapshot: over ?? snapshot,
      gaps: gaps,
      now: now ?? testNow,
      language: language,
      config: config,
    ),
  );

  Set<String> rulesOf(Verdict verdict) => {
    for (final issue in verdict.issues) issue.ruleId,
  };

  group('a sound draft passes', () {
    test('in every language', () async {
      for (final locale in ['en-LK', 'si-LK', 'ta-LK']) {
        final written = synthesizer.compose(
          snapshot: snapshot,
          gaps: const [],
          locale: locale,
          now: testNow,
        );

        final verdict = judgeDraft(
          written,
          language: languageOf(locale).language,
        );

        expect(verdict.decision, JudgeDecision.pass, reason: locale);
        expect(verdict.issues, isEmpty);
        expect(verdict.rulesetVersion, judgeRulesetVersion);
      }
    });

    test('with an older forecast, a missing issue time or sensors', () async {
      final sensor = InMemoryObservationSource()
        ..report(
          WeatherObservation(
            stationId: 'field-7',
            observedAt: testNow.subtract(const Duration(minutes: 5)),
            temperatureTenthsC: 281,
            humidityPercent: 74,
            rainLastHourTenthsMm: 0,
          ),
        );
      final variants = [
        await weatherResult(runAge: const Duration(hours: 10)),
        await weatherResult(),
        await weatherResult(sensors: [sensor]),
        await weatherResult(
          http: FakeHttp(forecast: ok(openMeteoBody(rain: null))),
        ),
      ];
      for (final variant in variants) {
        final over = snapshotOf({'t1': variant});
        final written = synthesizer.compose(
          snapshot: over,
          gaps: const [],
          locale: 'en-LK',
          now: testNow,
        );

        expect(judgeDraft(written, over: over).decision, JudgeDecision.pass);
      }
    });

    test('when one task failed and says so, and another succeeded', () {
      final over = snapshotOf(
        {'t1': result},
        tasks: [
          record('t1', TaskState.succeeded),
          record('t2', TaskState.failed, operation: 'soil.assess'),
        ],
      );
      final written = synthesizer.compose(
        snapshot: over,
        gaps: const [SettledGap(taskId: 't2', reason: 'failed')],
        locale: 'en-LK',
        now: testNow,
      );

      final verdict = judgeDraft(
        written,
        over: over,
        gaps: const [SettledGap(taskId: 't2', reason: 'failed')],
      );

      expect(verdict.decision, JudgeDecision.pass);
    });
  });

  /// Each case damages a good draft in one way. The judge must refuse it,
  /// name the rule, and ask for the right action.
  group('a damaged draft is refused', () {
    final cases =
        <
          String,
          ({
            Draft Function(Draft good) damage,
            String rule,
            IssueAction action,
            JudgeDecision decision,
          })
        >{
          'claim runs past the end of the text': (
            damage: (d) => changeClaims(d, {0: (c) => copyClaim(c, end: 9999)}),
            rule: 'SHP-01',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'claims overlap': (
            damage: (d) => changeClaims(d, {1: (c) => copyClaim(c, start: 3)}),
            rule: 'SHP-01',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'two claims share an id': (
            damage: (d) => changeClaims(d, {1: (c) => copyClaim(c, id: 'c1')}),
            rule: 'SHP-02',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'answer in the wrong language': (
            damage: (d) => copyDraft(d, language: 'si'),
            rule: 'SHP-03',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'a fact with no citation': (
            damage: (d) =>
                changeClaims(d, {0: (c) => copyClaim(c, citations: [])}),
            rule: 'GRD-01',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'a citation to evidence that does not exist': (
            damage: (d) => changeClaims(d, {
              0: (c) => copyClaim(
                c,
                citations: [
                  Citation(
                    evidenceId: 'E99',
                    evidenceVersion: 1,
                    shownAs: c.citations.single.shownAs,
                    shownIssuedAt: c.citations.single.shownIssuedAt,
                  ),
                ],
              ),
            }),
            rule: 'GRD-01',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'a claim about a task with no result': (
            damage: (d) => changeClaims(d, {
              0: (c) => copyClaim(c, taskIds: ['t9']),
            }),
            rule: 'GRD-02',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'one digit of a number changed': (
            damage: (d) => changeClaims(d, {
              0: (c) => copyClaim(
                c,
                values: [
                  _value(c.values.single, value: c.values.single.value + 1),
                ],
              ),
            }),
            rule: 'GRD-03',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'a number in the wrong unit': (
            damage: (d) => changeClaims(d, {
              0: (c) => copyClaim(
                c,
                values: [_value(c.values.single, unit: tenthsC)],
              ),
            }),
            rule: 'GRD-03',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'a number whose evidence the claim does not cite': (
            damage: (d) => changeClaims(d, {
              0: (c) => copyClaim(
                c,
                values: [
                  _value(c.values.single, evidenceId: observationEvidenceId),
                ],
              ),
            }),
            rule: 'GRD-04',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'text says current but the forecast is dated': (
            damage: (d) => d,
            rule: 'FRS-01',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'text states a different issue time': (
            damage: (d) => changeClaims(d, {
              0: (c) => copyClaim(
                c,
                citations: [
                  Citation(
                    evidenceId: c.citations.single.evidenceId,
                    evidenceVersion: 1,
                    shownAs: c.citations.single.shownAs,
                    shownIssuedAt: testNow,
                  ),
                ],
              ),
            }),
            rule: 'FRS-02',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'the caveat about the forecast age is missing': (
            damage: (d) => removeClaims(d, (c) => c.kind == ClaimKind.caveat),
            rule: 'FRS-03',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
          'a limitation for a failed task is left out': (
            damage: (d) => d,
            rule: 'COV-01',
            action: IssueAction.redraft,
            decision: JudgeDecision.revise,
          ),
        };

    for (final MapEntry(key: name, value: scenario) in cases.entries) {
      test(name, () {
        var over = snapshot;
        var now = testNow;
        var gaps = const <SettledGap>[];
        if (name.startsWith('text says current')) {
          now = testNow.add(const Duration(hours: 7));
        }
        if (name.startsWith('a limitation for a failed')) {
          over = snapshotOf(
            {'t1': result},
            tasks: [
              record('t1', TaskState.succeeded),
              record('t2', TaskState.failed, operation: 'soil.assess'),
            ],
          );
        }

        final verdict = judgeDraft(
          scenario.damage(draft),
          over: over,
          now: now,
          gaps: gaps,
        );

        expect(verdict.decision, scenario.decision);
        expect(rulesOf(verdict), contains(scenario.rule));
        expect(
          verdict.issues
              .firstWhere((issue) => issue.ruleId == scenario.rule)
              .action,
          scenario.action,
        );
      });
    }
  });

  group('rules with their own setups', () {
    test('a claim cutting a character in half', () {
      final emoji = String.fromCharCode(0x1f327);
      final over = copyDraft(
        draft,
        text: 'a$emoji',
        claims: [
          DraftClaim(
            id: 'c1',
            kind: ClaimKind.limitation,
            start: 0,
            end: 2,
            taskIds: const ['t1'],
          ),
        ],
      );

      expect(rulesOf(judgeDraft(over)), contains('SHP-01'));
    });

    test('too long, or too many claims', () {
      expect(
        rulesOf(judgeDraft(draft, config: const JudgeConfig(maxLength: 20))),
        contains('SHP-02'),
      );
      expect(
        rulesOf(judgeDraft(draft, config: const JudgeConfig(maxClaims: 2))),
        contains('SHP-02'),
      );
    });

    test('the size limits grow with the number of tasks', () async {
      final one = JudgeConfig(maxClaims: draft.claims.length - 1);
      final snapshot = snapshotOf({
        't1': await weatherResult(),
        't2': await weatherResult(),
      });
      final issues = const DraftSizeRule().check(
        JudgeInput(
          draft: draft,
          snapshot: snapshot,
          gaps: const [],
          now: testNow,
          language: 'en',
          config: one,
        ),
        issuesSoFar: const [],
      );

      expect(rulesOf(judgeDraft(draft, config: one)), contains('SHP-02'));
      expect(issues, isEmpty);
    });

    test('a shape fault stops the later checks', () {
      final broken = changeClaims(draft, {
        0: (c) => copyClaim(c, end: 9999, citations: []),
      });

      expect(rulesOf(judgeDraft(broken)), {'SHP-01'});
    });

    test('"no rain" claimed when the provider gave no rain value', () async {
      final noRain = await weatherResult(
        http: FakeHttp(forecast: ok(openMeteoBody(rain: null))),
      );
      final over = snapshotOf({'t1': noRain});
      final honest = synthesizer.compose(
        snapshot: over,
        gaps: const [],
        locale: 'en-LK',
        now: testNow,
      );
      final evidence = noRain.evidence.single;
      final lie = appendLine(
        honest,
        'Forecast rain: 0 mm.',
        kind: ClaimKind.fact,
        citations: [
          Citation(
            evidenceId: evidence.id,
            evidenceVersion: 1,
            shownAs: Freshness.current,
            shownIssuedAt: evidence.issuedAt,
          ),
        ],
        values: [
          BoundValue(
            taskId: 't1',
            field: 'rainTenthsMm',
            value: 0,
            unit: tenthsMm,
            evidenceId: evidence.id,
            evidenceVersion: 1,
          ),
        ],
      );

      final verdict = judgeDraft(lie, over: over);

      expect(verdict.decision, JudgeDecision.revise);
      expect(rulesOf(verdict), contains('GRD-03'));
    });

    test('a partial result must state what is missing', () async {
      final noRain = await weatherResult(
        http: FakeHttp(forecast: ok(openMeteoBody(rain: null))),
      );
      final over = snapshotOf({'t1': noRain});
      final honest = synthesizer.compose(
        snapshot: over,
        gaps: const [],
        locale: 'en-LK',
        now: testNow,
      );

      final hidden = removeClaims(
        honest,
        (c) => c.kind == ClaimKind.limitation,
      );

      expect(rulesOf(judgeDraft(hidden, over: over)), contains('COV-03'));
    });

    test('a settled gap must be stated', () {
      final verdict = judgeDraft(
        draft,
        gaps: const [SettledGap(taskId: 't2', reason: 'failed')],
      );

      expect(rulesOf(verdict), contains('COV-02'));
    });

    test('a task with a result that the answer ignores', () {
      final onlyLimit = copyDraft(
        draft,
        claims: [
          DraftClaim(
            id: 'c1',
            kind: ClaimKind.fact,
            start: 0,
            end: 5,
            taskIds: const ['t9'],
          ),
        ],
      );

      expect(rulesOf(judgeDraft(onlyLimit)), contains('COV-04'));
    });

    test('advice stops resting on an old forecast', () {
      final now = testNow.add(const Duration(hours: 30));
      final evidence = result.evidence.single;
      final advice = appendLine(
        draft,
        'Spray today.',
        kind: ClaimKind.advice,
        citations: [
          Citation(
            evidenceId: evidence.id,
            evidenceVersion: 1,
            shownAs: Freshness.dated,
            shownIssuedAt: evidence.issuedAt,
          ),
        ],
      );
      // The older lines are not what this test is about.
      final onlyAdvice = copyDraft(
        advice,
        claims: advice.claims
            .map(
              (c) => c.citations.isEmpty
                  ? c
                  : copyClaim(
                      c,
                      citations: [
                        Citation(
                          evidenceId: c.citations.single.evidenceId,
                          evidenceVersion: 1,
                          shownAs: Freshness.dated,
                          shownIssuedAt: c.citations.single.shownIssuedAt,
                        ),
                      ],
                    ),
            )
            .toList(),
      );

      final verdict = judgeDraft(onlyAdvice, now: now);

      expect(verdict.decision, JudgeDecision.revise);
      expect(verdict.tasksToRevise, {'t1'});
      expect(rulesOf(verdict), contains('FRS-04'));
    });

    test('advice does not rest on a forecast of unknown age', () async {
      final untimed = await weatherResult();
      final over = snapshotOf({'t1': untimed});
      final report = synthesizer.compose(
        snapshot: over,
        gaps: const [],
        locale: 'en-LK',
        now: testNow,
      );
      final advice = appendLine(
        report,
        'Spray today.',
        kind: ClaimKind.advice,
        citations: report.claims.first.citations,
      );

      expect(judgeDraft(report, over: over).decision, JudgeDecision.pass);
      final verdict = judgeDraft(advice, over: over);
      expect(verdict.decision, JudgeDecision.revise);
      expect(rulesOf(verdict), contains('FRS-04'));
    });

    test('advice is fine on a recent forecast', () {
      final evidence = result.evidence.single;
      final advice = appendLine(
        draft,
        'Spray today.',
        kind: ClaimKind.advice,
        citations: [
          Citation(
            evidenceId: evidence.id,
            evidenceVersion: 1,
            shownAs: Freshness.current,
            shownIssuedAt: evidence.issuedAt,
          ),
        ],
      );

      expect(judgeDraft(advice).decision, JudgeDecision.pass);
    });

    test('an expired forecast is fetched again, not reported', () {
      final later = DateTime.utc(2026, 12, 20);

      final verdict = judgeDraft(draft, now: later);

      expect(verdict.decision, JudgeDecision.revise);
      expect(verdict.tasksToRevise, {'t1'});
      expect(rulesOf(verdict), contains('FRS-05'));
    });

    test('evidence that does not cover the forecast day is rerun', () {
      final narrow = copyEvidence(
        result.evidence.single,
        validUntil: DateTime.utc(2026, 12, 19, 6),
      );
      final over = snapshotOf({
        't1': withEvidence(result, [narrow]),
      });

      final verdict = judgeDraft(draft, over: over);

      expect(verdict.decision, JudgeDecision.revise);
      expect(verdict.tasksToRevise, {'t1'});
      expect(rulesOf(verdict), contains('APP-01'));
    });

    test('an answer of only limitations is refused', () {
      final over = snapshotOf(
        const {},
        tasks: [record('t1', TaskState.failed)],
      );
      final written = synthesizer.compose(
        snapshot: over,
        gaps: const [],
        locale: 'en-LK',
        now: testNow,
      );

      final verdict = judgeDraft(written, over: over);

      expect(verdict.decision, JudgeDecision.abstain);
      expect(rulesOf(verdict), {'COV-05'});
    });

    test('a task that can be rerun wins over refusing', () {
      final verdict = judgeDraft(
        removeClaims(draft, (c) => c.kind == ClaimKind.fact),
        now: DateTime.utc(2026, 12, 20),
      );

      expect(verdict.decision, JudgeDecision.revise);
      expect(rulesOf(verdict), isNot(contains('COV-05')));
    });
  });

  group('the verdict', () {
    JudgeInput input() => JudgeInput(
      draft: draft,
      snapshot: snapshot,
      gaps: const [],
      now: testNow,
      language: 'en',
    );

    DeterministicJudge withRule(List<Issue> issues) =>
        DeterministicJudge(rules: [_FixedRule(issues)]);

    Issue issue(
      IssueAction action,
      IssueTarget target, {
      IssueCode code = IssueCode.stale,
    }) => Issue(ruleId: 'TST-01', code: code, target: target, action: action);

    test('is the same every time', () {
      final first = judge.evaluate(input());
      final second = judge.evaluate(input());

      expect(second.decision, first.decision);
      expect(second.issues.length, first.issues.length);
    });

    test('refresh or rerun of a task revises that task', () {
      final verdict = withRule([
        issue(IssueAction.refresh, const IssueTarget.task('t1')),
      ]).evaluate(input());

      expect(verdict.decision, JudgeDecision.revise);
      expect(verdict.tasksToRevise, {'t1'});
      expect(verdict.redraftOnly, isFalse);
    });

    test('redraft alone is a revise that needs no task', () {
      final verdict = withRule([
        issue(IssueAction.redraft, const IssueTarget.synth()),
      ]).evaluate(input());

      expect(verdict.decision, JudgeDecision.revise);
      expect(verdict.redraftOnly, isTrue);
    });

    test('stop and policy issues abstain', () {
      for (final found in [
        issue(IssueAction.stop, const IssueTarget.synth()),
        issue(
          IssueAction.redraft,
          const IssueTarget.synth(),
          code: IssueCode.policy,
        ),
      ]) {
        expect(
          withRule([found]).evaluate(input()).decision,
          JudgeDecision.abstain,
        );
      }
    });

    test('only asking the user also abstains', () {
      final verdict = withRule([
        issue(IssueAction.ask, const IssueTarget.input('date')),
      ]).evaluate(input());

      expect(verdict.decision, JudgeDecision.abstain);
    });

    test('an action that does not suit its target is a checked refusal', () {
      final bad = [
        issue(IssueAction.refresh, const IssueTarget.task('unknown')),
        issue(IssueAction.refresh, const IssueTarget.synth()),
        issue(IssueAction.redraft, const IssueTarget.task('t1')),
        issue(IssueAction.ask, const IssueTarget.task('t1')),
      ];
      for (final found in bad) {
        final verdict = withRule([found]).evaluate(input());

        expect(verdict.decision, JudgeDecision.abstain, reason: '$found');
        expect(rulesOf(verdict), contains('JDG-01'));
      }
    });

    test('a verdict cannot disagree with its issues', () {
      expect(
        () => Verdict(
          decision: JudgeDecision.pass,
          rulesetVersion: 'x',
          issues: [issue(IssueAction.stop, const IssueTarget.synth())],
        ),
        throwsArgumentError,
      );
      expect(
        () => Verdict(decision: JudgeDecision.abstain, rulesetVersion: 'x'),
        throwsArgumentError,
      );
    });
  });

  group('an optional reviewer can only make the verdict stricter', () {
    test('runs only when every rule passed', () {
      final reviewer = _CountingReviewer();

      judge.evaluate(
        JudgeInput(
          draft: draft,
          snapshot: snapshot,
          gaps: const [],
          now: DateTime.utc(2026, 12, 20),
          language: 'en',
        ),
      );
      final failing = DeterministicJudge(reviewStages: [reviewer]).evaluate(
        JudgeInput(
          draft: draft,
          snapshot: snapshot,
          gaps: const [],
          now: DateTime.utc(2026, 12, 20),
          language: 'en',
        ),
      );

      expect(failing.decision, JudgeDecision.revise);
      expect(reviewer.calls, 0);
    });

    test('can veto a draft that passed', () {
      final reviewer = _CountingReviewer(
        found: [
          Issue(
            ruleId: 'SEM-01',
            code: IssueCode.uncertain,
            target: const IssueTarget.synth(),
            action: IssueAction.stop,
          ),
        ],
      );

      final verdict = DeterministicJudge(reviewStages: [reviewer]).evaluate(
        JudgeInput(
          draft: draft,
          snapshot: snapshot,
          gaps: const [],
          now: testNow,
          language: 'en',
        ),
      );

      expect(reviewer.calls, 1);
      expect(verdict.decision, JudgeDecision.abstain);
    });

    test('cannot ask for a task to be run again', () {
      final reviewer = _CountingReviewer(
        found: [
          Issue(
            ruleId: 'SEM-01',
            code: IssueCode.uncertain,
            target: const IssueTarget.task('t1'),
            action: IssueAction.rerun,
          ),
        ],
      );

      expect(
        () => DeterministicJudge(reviewStages: [reviewer]).evaluate(
          JudgeInput(
            draft: draft,
            snapshot: snapshot,
            gaps: const [],
            now: testNow,
            language: 'en',
          ),
        ),
        throwsArgumentError,
      );
    });
  });
}

BoundValue _value(
  BoundValue v, {
  int? value,
  String? unit,
  String? evidenceId,
}) => BoundValue(
  taskId: v.taskId,
  field: v.field,
  value: value ?? v.value,
  unit: unit ?? v.unit,
  evidenceId: evidenceId ?? v.evidenceId,
  evidenceVersion: v.evidenceVersion,
);

class _FixedRule implements JudgeRule {
  _FixedRule(this.issues);

  final List<Issue> issues;

  @override
  String get id => 'TST-01';

  @override
  JudgeStage get stage => JudgeStage.coverage;

  @override
  List<Issue> check(JudgeInput input, {required List<Issue> issuesSoFar}) =>
      issues;
}

class _CountingReviewer implements ReviewStage {
  _CountingReviewer({this.found = const []});

  final List<Issue> found;
  int calls = 0;

  @override
  List<Issue> review(JudgeInput input) {
    calls++;
    return found;
  }
}
