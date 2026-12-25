import 'package:croptimum_contracts/croptimum_contracts.dart'
    show ExecutionSite, JudgeDecision;
// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/answer_sites.dart';
import 'assistant_controller.dart';

/// Chooses where the Synthesizer and the Judge run. Development only.
class AnswerSiteSelectors extends StatelessWidget {
  const AnswerSiteSelectors({required this.controller, super.key});

  final AssistantController controller;

  @override
  Widget build(BuildContext context) {
    final sites = controller.sites;
    return Card(
      key: const Key('answer-sites'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Development test',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            _selector(
              'Synthesizer',
              sites?.writer,
              controller.setSynthesizerSite,
            ),
            _selector('Judge', sites?.judge, controller.setJudgeSite),
            Text(
              sites == null
                  ? 'Auto: the app decides, as usual.'
                  : 'No fallback: a site that is unavailable is reported.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _selector(
    String name,
    ExecutionSite? site,
    void Function(ExecutionSite?) choose,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(width: 88, child: Text(name)),
        SegmentedButton<ExecutionSite?>(
          key: Key('site-${name.toLowerCase()}'),
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(value: null, label: Text('Auto')),
            for (final site in const [ExecutionSite.local, ExecutionSite.cloud])
              ButtonSegment(value: site, label: Text(siteName(site))),
          ],
          selected: {site},
          onSelectionChanged: controller.isRunning
              ? null
              : (value) => choose(value.single),
        ),
      ],
    ),
  );
}

/// Who wrote, who judged and what came of it, also when nothing was shown.
/// Development only.
class AnswerTestCard extends StatelessWidget {
  const AnswerTestCard(this.test, {super.key});

  final AnswerTest test;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final passed = test.end == AnswerTestEnd.passed;
    final color = passed
        ? theme.colorScheme.surfaceContainerHighest
        : theme.colorScheme.errorContainer;
    return Card(
      key: const Key('answer-test'),
      color: color,
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Development test', style: theme.textTheme.labelLarge),
              Text(
                'Synthesizer: ${siteName(test.sites.writer)}   '
                'Judge: ${siteName(test.sites.judge)}',
              ),
              const SizedBox(height: 4),
              Text(
                switch (test.end) {
                  AnswerTestEnd.passed => 'PASSED and shown above the facts.',
                  AnswerTestEnd.refusedByRules =>
                    'REFUSED by the fixed rules. Only the facts are shown.',
                  AnswerTestEnd.refusedByJudge =>
                    'REFUSED by the Judge. Only the facts are shown.',
                  AnswerTestEnd.notInFacts =>
                    'The Synthesizer found no answer in the facts. '
                        'The Judge was not asked.',
                  AnswerTestEnd.unavailable =>
                    'UNAVAILABLE. No other site was used. '
                        'Only the facts are shown.',
                  AnswerTestEnd.noFacts =>
                    'No checked facts, so no model was asked.',
                },
                key: const Key('answer-test-end'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (test.problem case final problem?) Text(problem),
              if (test.fault case final fault?)
                Text('Fixed rules: refused (${fault.name})'),
              if (test.restricted)
                const Text('Pesticide check: refused (banned or restricted)'),
              if (test.verdict case final verdict?)
                Text(
                  "Judge's verdict: "
                  '${verdict == JudgeDecision.pass ? 'PASS' : 'ABSTAIN'}',
                ),
              if (test.judgeReason case final reason?) Text('Reason: $reason'),
              if (test.judgeRead case final read?)
                Text('The Judge read $read.', style: theme.textTheme.bodySmall),
              if (test.draft case final draft?) ...[
                const SizedBox(height: 8),
                Text(
                  passed ? 'Draft' : 'Draft, NOT an approved answer',
                  key: const Key('answer-test-draft-title'),
                  style: theme.textTheme.labelLarge,
                ),
                Text(
                  draft,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontStyle: passed ? null : FontStyle.italic,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
