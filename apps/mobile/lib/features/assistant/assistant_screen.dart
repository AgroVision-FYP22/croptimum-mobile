import 'package:croptimum_contracts/croptimum_contracts.dart'
    show ExecutionSite, TaskState;
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';

import '../../app/answer_sites.dart';
import '../../app/assistant_turn.dart';
import 'answer_sections.dart';
import 'answer_test_views.dart';
import 'answer_text.dart';
import 'assistant_controller.dart';
import 'local_model_setup.dart';

/// A question box, an optional photo, the tasks as they run, and then the
/// answer with the tasks folded away below it.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({required this.controller, super.key});

  final AssistantController controller;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final _question = TextEditingController();

  AssistantController get controller => widget.controller;

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 15)),
    );
    if (picked == null) return;
    controller.setPickedDate(
      '${picked.year.toString().padLeft(4, '0')}-'
      '${picked.month.toString().padLeft(2, '0')}-'
      '${picked.day.toString().padLeft(2, '0')}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ask Croptimum')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (controller.service.localModel case final model?)
                LocalModelSetup(model: model, enabled: !controller.isRunning),
              if (!kReleaseMode && controller.service.choosesSites)
                AnswerSiteSelectors(controller: controller),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'en-LK', label: Text('English')),
                  ButtonSegment(value: 'si-LK', label: Text('සිංහල')),
                  ButtonSegment(value: 'ta-LK', label: Text('தமிழ்')),
                ],
                selected: {controller.locale},
                onSelectionChanged: controller.isRunning
                    ? null
                    : (value) => controller.setLocale(value.single),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('assistant-question'),
                controller: _question,
                enabled: !controller.isRunning,
                minLines: 2,
                maxLines: 4,
                textInputAction: TextInputAction.newline,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'Your question',
                  hintText: 'Will it rain in Kandy tomorrow?',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (controller.pickPhoto != null)
                    controller.photoReference == null
                        ? OutlinedButton.icon(
                            key: const Key('assistant-attach'),
                            onPressed: controller.isRunning
                                ? null
                                : controller.attachPhoto,
                            icon: const Icon(Icons.photo_camera_outlined),
                            label: const Text('Attach photo'),
                          )
                        : InputChip(
                            key: const Key('assistant-photo'),
                            avatar: const Icon(Icons.photo, size: 18),
                            label: const Text('Photo attached'),
                            onDeleted: controller.isRunning
                                ? null
                                : controller.clearPhoto,
                          ),
                  controller.pickedDate == null
                      ? OutlinedButton.icon(
                          key: const Key('assistant-date'),
                          onPressed: controller.isRunning ? null : _pickDate,
                          icon: const Icon(Icons.event),
                          label: const Text('Choose day'),
                        )
                      : InputChip(
                          key: const Key('assistant-picked-date'),
                          avatar: const Icon(Icons.event, size: 18),
                          label: Text(controller.pickedDate!),
                          onDeleted: controller.isRunning
                              ? null
                              : () => controller.setPickedDate(null),
                        ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      key: const Key('assistant-ask'),
                      onPressed: controller.isRunning
                          ? null
                          : () => controller.ask(_question.text),
                      child: const Text('Ask'),
                    ),
                  ),
                  if (controller.isRunning) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      key: const Key('assistant-cancel'),
                      onPressed: controller.cancel,
                      child: const Text('Cancel'),
                    ),
                  ],
                ],
              ),
              if (controller.isRunning)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
              if (controller.error != null)
                _Notice(
                  key: const Key('assistant-error'),
                  icon: Icons.error_outline,
                  text: controller.error!,
                ),
              if (controller.answer case final answer?) ...[
                _AnswerCard(answer),
                if (answer.siteTest case final AnswerTest test
                    when !kReleaseMode)
                  AnswerTestCard(test),
                if (controller.tasks.isNotEmpty)
                  _Workings(
                    // A new question starts folded again.
                    key: ValueKey('workings-${answer.turnId}'),
                    tasks: controller.tasks,
                    planSource: answer.planSource,
                  ),
              ] else
                for (final task in controller.tasks) _TaskTile(task: task),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.task});

  final AssistantTask task;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: Key('task-${task.id}'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_icon(task.state), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    task.label.isEmpty ? task.operation : task.label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(task.state.name),
              ],
            ),
            Text(
              [
                task.id,
                task.operation,
                if (task.site != null)
                  task.site == ExecutionSite.cloud ? 'Cloud' : 'Phone',
              ].join(' · '),
            ),
            Text(task.summary),
            for (final finding in task.findings)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('• $finding'),
              ),
          ],
        ),
      ),
    );
  }

  IconData _icon(TaskState state) => switch (state) {
    TaskState.succeeded => Icons.check_circle_outline,
    TaskState.partial => Icons.warning_amber,
    TaskState.failed || TaskState.timedOut => Icons.error_outline,
    _ => Icons.hourglass_empty,
  };
}

class _AnswerCard extends StatelessWidget {
  const _AnswerCard(this.answer);

  final AssistantAnswer answer;

  @override
  Widget build(BuildContext context) {
    final text = answer.text;
    final notice = answer.notice;
    return Card(
      key: const Key('assistant-answer'),
      color: Theme.of(context).colorScheme.secondaryContainer,
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (text != null)
              if (answer.parts case final parts?)
                AnswerSections(parts: parts, tasks: answer.tasks)
              else
                AnswerText(text),
            if (text == null && notice != null && notice.isNotEmpty)
              Text(notice),
            if (text != null && notice != null && notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(notice),
              ),
            if (answer.answeredBy case final site? when text != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(switch (site) {
                  ExecutionSite.cloud => 'Answer written by: Cloud',
                  ExecutionSite.local => 'Answer written by: Phone',
                }, style: Theme.of(context).textTheme.bodySmall),
              ),
          ],
        ),
      ),
    );
  }
}

/// The plan and each agent's findings, folded away below the answer. While the
/// question is still running, the same tasks are shown open instead.
class _Workings extends StatelessWidget {
  const _Workings({required this.tasks, required this.planSource, super.key});

  final List<AssistantTask> tasks;
  final PlanSource? planSource;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      key: const Key('assistant-workings'),
      title: Text(
        'How this was worked out',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      dense: true,
      shape: const Border(),
      tilePadding: const EdgeInsets.symmetric(horizontal: 4),
      childrenPadding: const EdgeInsets.only(bottom: 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (planSource case final source?)
          Text(switch (source) {
            PlanSource.languageModel => 'Planned by the local model',
            PlanSource.cloudModel => 'Planned in the cloud',
            PlanSource.keywords => 'Planned by keywords',
          }, style: Theme.of(context).textTheme.bodySmall),
        for (final task in tasks) _TaskTile(task: task),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Icon(icon),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
