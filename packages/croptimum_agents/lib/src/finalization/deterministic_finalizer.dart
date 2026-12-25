import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../judge/deterministic_judge.dart';
import '../judge/issue.dart';
import '../judge/judge_input.dart';
import '../judge/verdict.dart';
import '../synthesis/draft.dart';
import '../synthesis/message_catalog.dart';
import '../synthesis/template_synthesizer.dart';

/// Joins the Synthesizer and the Judge behind the executor's finalizer port.
///
/// No language model is involved. The executor counts how many times a
/// `REVISE` may be followed; this class only decides and explains.
class DeterministicFinalizer implements WorkflowFinalizer {
  DeterministicFinalizer({
    TemplateSynthesizer? synthesizer,
    this.judge = const DeterministicJudge(),
    DateTime Function()? clock,
    this.policy = const FreshnessPolicy(),
    this.judgeConfig = const JudgeConfig(),
  }) : synthesizer = synthesizer ?? TemplateSynthesizer(policy: policy),
       _clock = clock ?? DateTime.now;

  final TemplateSynthesizer synthesizer;
  final DeterministicJudge judge;
  final FreshnessPolicy policy;

  /// How the Judge reads each agent's results: add an agent's payload views
  /// here so its numbers can be checked.
  final JudgeConfig judgeConfig;
  final DateTime Function() _clock;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final language = languageOf(locale).language;
    final catalog = messageCatalogs[language]!;
    if (!deadline.isAfter(_clock().toUtc())) {
      return _abstain(catalog.render('abstain.not_verified', const {}));
    }

    var attempt = _judged(snapshot, gaps, locale, language);
    // A forecast can cross an age limit while the answer is being written. One
    // fresh attempt at the new time settles that; anything else is a defect.
    if (attempt.verdict.redraftOnly) {
      attempt = _judged(snapshot, gaps, locale, language);
    }

    final verdict = attempt.verdict;
    switch (verdict.decision) {
      case JudgeDecision.pass:
        return CheckedFacts(attempt.draft);
      case JudgeDecision.revise:
        final tasks = verdict.tasksToRevise;
        return tasks.isEmpty
            ? _abstain(catalog.render('abstain.not_verified', const {}))
            : FinalizationProposal(
                decision: JudgeDecision.revise,
                taskIdsToRevise: tasks,
              );
      case JudgeDecision.abstain:
        return _abstain(_reason(attempt, catalog));
    }
  }

  ({Draft draft, Verdict verdict}) _judged(
    WorkflowSnapshot snapshot,
    List<SettledGap> gaps,
    String locale,
    String language,
  ) {
    final now = _clock().toUtc();
    final draft = synthesizer.compose(
      snapshot: snapshot,
      gaps: gaps,
      locale: locale,
      now: now,
    );
    final verdict = judge.evaluate(
      JudgeInput(
        draft: draft,
        snapshot: snapshot,
        gaps: gaps,
        now: now,
        language: language,
        policy: policy,
        config: judgeConfig,
      ),
    );
    return (draft: draft, verdict: verdict);
  }

  /// The words shown when the answer is refused.
  String _reason(
    ({Draft draft, Verdict verdict}) attempt,
    MessageCatalog catalog,
  ) {
    final issues = attempt.verdict.issues;
    if (issues.every((issue) => issue.action == IssueAction.ask)) {
      return catalog.render('abstain.needs_input', const {});
    }
    final onlyLimitations = attempt.draft.claims.every(
      (claim) => claim.kind == ClaimKind.limitation,
    );
    // An answer made only of limitations already says what is missing.
    return onlyLimitations && attempt.draft.text.trim().isNotEmpty
        ? attempt.draft.text
        : catalog.render('abstain.not_verified', const {});
  }

  FinalizationProposal _abstain(String reason) =>
      FinalizationProposal(decision: JudgeDecision.abstain, safeReason: reason);
}

/// An answer that passed every check, still split by the task each part is from,
/// so that a later step can give each worker a fair share.
class CheckedFacts extends FinalizationProposal {
  CheckedFacts(Draft draft)
    : byTask = _split(draft),
      super(decision: JudgeDecision.pass, finalText: draft.text);

  /// The parts of [finalText], in order. Joined by line breaks they are equal
  /// to it.
  final List<String> byTask;

  static List<String> _split(Draft draft) {
    final parts = <List<String>>[];
    String? task;
    for (final claim in draft.claims) {
      if (parts.isEmpty || claim.taskIds.first != task) parts.add([]);
      task = claim.taskIds.first;
      parts.last.add(draft.textOf(claim));
    }
    return List.unmodifiable([for (final part in parts) part.join('\n')]);
  }
}
