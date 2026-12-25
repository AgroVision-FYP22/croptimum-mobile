import 'dart:math';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/foundation.dart';

import 'cloud_finalizer.dart';
import 'cloud_tasks.dart';
import 'turn_inputs/turn_inputs.dart';

/// Lets a developer choose where the Synthesizer and the Judge run, each on its
/// own (ADR 0024), with `--dart-define=CROPTIMUM_ANSWER_SITES=true`. A release
/// build has neither the choice nor the behaviour.
const answerSitesSwitch =
    !kReleaseMode && bool.fromEnvironment('CROPTIMUM_ANSWER_SITES');

/// Where each stage of one test must run.
typedef AnswerSites = ({ExecutionSite writer, ExecutionSite judge});

enum AnswerTestEnd {
  /// The answer is shown above the checked facts.
  passed,
  refusedByRules,
  refusedByJudge,

  /// The phone's Synthesizer said that the facts hold no answer.
  notInFacts,

  /// A chosen stage could not run. Nothing took its place.
  unavailable,

  /// The checked facts were refused, so no model was asked.
  noFacts,
}

/// What happened in one test of chosen sites. For developers only.
class AnswerTest {
  const AnswerTest(
    this.sites,
    this.end, {
    this.draft,
    this.fault,
    this.restricted = false,
    this.verdict,
    this.judgeReason,
    this.judgeRead,
    this.problem,
  });

  final AnswerSites sites;
  final AnswerTestEnd end;

  /// What the Synthesizer wrote. It is an answer only when [end] is
  /// [AnswerTestEnd.passed].
  final String? draft;

  /// Why the phone's fixed rules refused [draft], if they did.
  final AnswerFault? fault;

  /// Whether [draft] names a banned or restricted pesticide.
  final bool restricted;

  /// What the Judge said. It is asked even when a rule has already refused the
  /// draft, so that it is measured on every draft.
  final JudgeDecision? verdict;
  final String? judgeReason;

  /// What the Judge was given.
  final String? judgeRead;

  /// Which chosen stage could not run, and why.
  final String? problem;
}

/// Has one chosen site write the answer and one chosen site judge it.
///
/// Every pair works the same way, so that pairs can be compared: the evidence
/// gate checks the facts, one draft is written, one ruling is made, and the
/// answer is shown above the facts only when everything passes it. There is no
/// second draft and no other site to fall back to: when a chosen stage cannot
/// run, [test] says so and the farmer reads the checked facts alone.
class ChosenSitesFinalizer implements WorkflowFinalizer {
  ChosenSitesFinalizer({
    required this.sites,
    required this.evidenceGate,
    required this.question,
    required this.plan,
    required this.inputs,
    required this.identities,
    required this.synthesizer,
    required this.judge,
    required this.client,
    required this.cloud,
    this.answerLimit = cloudAnswerLimit,
  });

  final AnswerSites sites;
  final WorkflowFinalizer evidenceGate;
  final String question;
  final ValidatedPlan plan;
  final TurnInputs inputs;
  final RequestIdentityGenerator identities;

  /// The phone's stages, or null when their adapters are not installed.
  final LocalAnswerSynthesizer? synthesizer;
  final LocalAnswerJudge? judge;

  /// Null when this turn may not use the cloud.
  final CloudFinalizationClient? client;
  final CloudTurn? cloud;

  /// The longest wait for one cloud stage.
  final Duration answerLimit;

  /// How the turn's test ended. Null until then.
  AnswerTest? get test => _test;
  AnswerTest? _test;

  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async {
    final gate = await evidenceGate.synthesizeAndJudge(
      snapshot: snapshot,
      gaps: gaps,
      locale: locale,
      deadline: deadline,
      cancellation: cancellation,
    );
    if (gate.decision != JudgeDecision.pass) {
      _test = AnswerTest(sites, AnswerTestEnd.noFacts);
      return gate;
    }
    final (:test, :answer) = await _run(
      _Turn(
        material: AnswerMaterial.of(
          question: question,
          gate: gate,
          snapshot: snapshot,
        ),
        snapshot: snapshot,
        locale: locale,
        deadline: deadline.subtract(AnsweringFinalizer.reserve),
        cancellation: cancellation,
      ),
    );
    _test = test;
    return answer == null
        ? gate
        : FinalizationProposal(
            decision: JudgeDecision.pass,
            finalText: '$answer\n\n${gate.finalText}',
          );
  }

  Future<({AnswerTest test, String? answer})> _run(_Turn turn) async {
    final written = await _write(turn);
    final draft = written.value;
    if (draft == null) {
      return (
        test: AnswerTest(
          sites,
          AnswerTestEnd.unavailable,
          problem:
              'Synthesizer (${siteName(sites.writer)}) was unavailable: '
              '${_sentence(written.problem)}',
        ),
        answer: null,
      );
    }
    if (sites.writer == ExecutionSite.local &&
        AnsweringPrompts.saysNotInFacts(draft.text)) {
      return (
        test: AnswerTest(sites, AnswerTestEnd.notInFacts, draft: draft.text),
        answer: null,
      );
    }

    // The phone's rules guard its small models. A draft that the cloud both
    // writes and judges is checked by the cloud's own rules, as it always is.
    final phoneRules =
        sites.writer == ExecutionSite.local ||
        sites.judge == ExecutionSite.local;
    final fault = phoneRules
        ? answerFault(
            question: turn.material.question,
            facts: turn.material.facts,
            answer: draft.text,
            doseLines: turn.material.doseLines,
          )
        : null;
    final restricted = namesRestrictedPesticide(draft.text);

    final ruled = await _judge(turn, draft);
    final ruling = ruled.value;
    final end = ruling == null
        ? AnswerTestEnd.unavailable
        : fault != null || restricted
        ? AnswerTestEnd.refusedByRules
        : ruling.approved == null
        ? AnswerTestEnd.refusedByJudge
        : AnswerTestEnd.passed;
    return (
      test: AnswerTest(
        sites,
        end,
        draft: draft.text,
        fault: fault,
        restricted: restricted,
        verdict: ruling == null
            ? null
            : ruling.approved == null
            ? JudgeDecision.abstain
            : JudgeDecision.pass,
        judgeReason: ruling?.reason,
        judgeRead: sites.judge == ExecutionSite.local
            ? 'the question, the answer and ${turn.material.facts.length} '
                  'characters of checked facts without amounts'
            : 'the question, the answer alone and every result of the tasks. '
                  'It did not see the checked facts shown below the answer',
        problem: ruling != null
            ? null
            : 'Judge (${siteName(sites.judge)}) was unavailable: '
                  '${_sentence(ruled.problem)}',
      ),
      answer: end == AnswerTestEnd.passed ? ruling!.approved : null,
    );
  }

  Future<StageReply<_Draft>> _write(_Turn turn) async {
    if (sites.writer == ExecutionSite.cloud) {
      return _inCloud(turn, (ask) async {
        final draft = await client!.writeDraft(
          snapshot: turn.snapshot,
          plan: plan,
          turnInputs: inputs.values,
          question: question,
          locale: turn.locale,
          requestId: identities.createId(),
          deadline: ask,
          cancellation: turn.cancellation,
        );
        return StageReply.said((text: draft.text, cited: draft.cited));
      });
    }
    final stage = synthesizer;
    final problem = stage == null
        ? _noAdapters
        : turn.material.unreadableIn(turn.locale);
    if (problem != null) return StageReply.failed(problem);
    final reply = await stage!.write(
      turn.material,
      deadline: turn.deadline,
      cancellation: turn.cancellation,
    );
    return switch (reply.value) {
      null => StageReply.failed(reply.problem!),
      '' => const StageReply.failed('the model wrote nothing'),
      final text => StageReply.said((text: text, cited: text)),
    };
  }

  Future<StageReply<_Ruling>> _judge(_Turn turn, _Draft draft) async {
    if (sites.judge == ExecutionSite.cloud) {
      return _inCloud(turn, (ask) async {
        final ruling = await client!.judgeDraft(
          draft.cited,
          snapshot: turn.snapshot,
          plan: plan,
          turnInputs: inputs.values,
          question: question,
          locale: turn.locale,
          requestId: identities.createId(),
          deadline: ask,
          cancellation: turn.cancellation,
        );
        final approved = ruling.approvedText;
        // The cloud may put its fixed safety lines first, and nothing else.
        if (approved != null &&
            approved != draft.text &&
            !approved.endsWith('\n\n${draft.text}')) {
          return const StageReply.failed('it approved another text');
        }
        return StageReply.said((approved: approved, reason: ruling.note));
      });
    }
    final stage = judge;
    final problem = stage == null
        ? _noAdapters
        : turn.material.unreadableIn(turn.locale);
    if (problem != null) return StageReply.failed(problem);
    final reply = await stage!.judge(
      turn.material,
      draft.text,
      deadline: turn.deadline,
      cancellation: turn.cancellation,
    );
    return switch (reply.value) {
      null => StageReply.failed(reply.problem!),
      final verdict => StageReply.said((
        approved: verdict == JudgeDecision.pass ? draft.text : null,
        reason: 'The phone Judge says only PASS or ABSTAIN, without a reason.',
      )),
    };
  }

  /// Runs one cloud stage, under the same conditions as any cloud answer.
  Future<StageReply<T>> _inCloud<T extends Object>(
    _Turn turn,
    Future<StageReply<T>> Function(DateTime deadline) ask,
  ) async {
    final cloud = this.cloud;
    final problem = cloud == null || client == null
        ? 'the cloud is off, not signed in, without consent or not reachable'
        : cloudObstacle(
            cloud: cloud,
            plan: plan,
            snapshot: turn.snapshot,
            question: question,
          );
    if (problem != null) return StageReply.failed(problem);
    final left = turn.deadline.difference(DateTime.now()).inMilliseconds;
    // The client waits a little past the deadline it is given.
    final wait =
        Duration(milliseconds: min(left, answerLimit.inMilliseconds)) -
        cloudReplyGrace;
    if (wait <= Duration.zero) return const StageReply.failed('no time left');
    try {
      return await ask(DateTime.now().toUtc().add(wait));
    } on CloudFailure catch (failure) {
      return StageReply.failed('$failure');
    }
  }

  static const _noAdapters = 'the trained adapters are not installed';
}

/// The word for [site] on screen.
String siteName(ExecutionSite site) =>
    site == ExecutionSite.cloud ? 'Cloud' : 'Phone';

/// [cited] is what the cloud's Judge reads: [text] with fact markers when the
/// cloud wrote it, and otherwise the same.
typedef _Draft = ({String text, String cited});

/// [approved] is null when the Judge refused the draft.
typedef _Ruling = ({String? approved, String? reason});

final class _Turn {
  const _Turn({
    required this.material,
    required this.snapshot,
    required this.locale,
    required this.deadline,
    required this.cancellation,
  });

  final AnswerMaterial material;
  final WorkflowSnapshot snapshot;
  final String locale;
  final DateTime deadline;
  final Future<void> cancellation;
}

String _sentence(String? text) =>
    text == null || text.endsWith('.') ? '$text' : '$text.';
