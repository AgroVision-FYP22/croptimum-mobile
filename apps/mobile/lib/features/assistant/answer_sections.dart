// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/assistant_turn.dart';
import 'answer_text.dart';

/// An answer written on the phone, laid out to be read at a glance:
///
/// 1. the short answer, large;
/// 2. one section for each agent's facts, with products and amounts apart;
/// 3. in each section, what limits those facts and where they come from, small.
///
/// Only the layout is decided here. Every word comes from the checked lines,
/// and a line of an unknown kind is shown as it is.
class AnswerSections extends StatelessWidget {
  const AnswerSections({required this.parts, required this.tasks, super.key});

  final AnswerParts parts;
  final List<AssistantTask> tasks;

  @override
  Widget build(BuildContext context) {
    final byTask = <String, List<AnswerLine>>{};
    for (final line in parts.lines) {
      byTask.putIfAbsent(line.taskId, () => []).add(line);
    }
    final labels = {for (final task in tasks) task.id: task.label};
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (parts.direct case final direct?)
            // Only a text the cloud wrote has more than one line.
            if (direct.contains('\n'))
              AnswerText(direct, key: const Key('answer-direct'))
            else
              Text(
                direct,
                key: const Key('answer-direct'),
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(height: 1.4),
              ),
          for (final MapEntry(key: taskId, value: lines) in byTask.entries)
            _Section(label: labels[taskId], lines: lines),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.label, required this.lines});

  /// The agent's name, or null for a note about the question itself.
  final String? label;
  final List<AnswerLine> lines;

  static const _headings = {
    'disease.guidance_intro',
    'pest.guidance_intro',
    'finding.heading',
  };
  static const _warning = 'disease.product_safety';
  static const _bookNote = 'disease.product_note';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = [
      for (final line in lines)
        if (!line.isNote || line.key == _warning || line.key == _bookNote) line,
    ];
    final notes = [
      for (final line in lines)
        if (!body.contains(line)) line,
    ];
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label case final label?)
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        for (final line in body)
          Padding(padding: const EdgeInsets.only(top: 8), child: _line(line)),
        for (final (index, note) in notes.indexed)
          Padding(
            padding: EdgeInsets.only(top: index == 0 ? 12 : 4),
            child: Text(
              note.text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: label == null
          ? column
          : DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(padding: const EdgeInsets.all(12), child: column),
            ),
    );
  }

  Widget _line(AnswerLine line) => switch (line.key) {
    _ when _headings.contains(line.key) => _Heading(line.text),
    'disease.products' => _ProductsHeading(line.text),
    'disease.product' => _Product(line.text),
    _warning => _Warning(line.text),
    _ => _Fact(line.text),
  };
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    _withoutEnd(text, ':'),
    style: Theme.of(context).textTheme.titleSmall
        ?.copyWith(fontWeight: FontWeight.bold),
  );
}

/// "Products the Department … lists for X (showing 3 of 14):", with the count
/// on a line of its own.
class _ProductsHeading extends StatelessWidget {
  const _ProductsHeading(this.text);

  final String text;

  static final _count = RegExp(r'^(.*) \((showing \d+ of \d+)\):$');

  @override
  Widget build(BuildContext context) {
    final match = _count.firstMatch(text);
    if (match == null) return _Heading(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Heading(match[1]!),
        Text(
          _capitalised(match[2]!),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// "- Name: amount; repeat; wait." as a name with one line for each part.
class _Product extends StatelessWidget {
  const _Product(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final line = text.startsWith('- ') ? text.substring(2) : text;
    final split = line.indexOf(': ');
    final name = split < 0 ? null : line.substring(0, split);
    final parts = _withoutEnd(
      split < 0 ? line : line.substring(split + 2),
      '.',
    ).split('; ');
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (name != null)
              Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final part in parts) _Bullet(_capitalised(part)),
          ],
        ),
      ),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber, size: 20, color: colors.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Label: text", with the label apart and several sentences as a list. Any
/// other line is shown as it is.
class _Fact extends StatelessWidget {
  const _Fact(this.text);

  final String text;

  static final _labelled = RegExp(r'^([^:.]{2,60}): (.+)$', dotAll: true);

  /// The space after a sentence, but not after a short form such as "spp.".
  static final _sentence = RegExp(r'(?<=[a-z0-9)]{2}[.;]) (?=[A-Z])');

  @override
  Widget build(BuildContext context) {
    final match = _labelled.firstMatch(text);
    if (match == null) return Text(text);
    final label = _readableDate(match[1]!);
    final sentences = match[2]!.split(_sentence);
    const bold = TextStyle(fontWeight: FontWeight.bold);
    if (sentences.length == 1) {
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '$label: '),
            TextSpan(
              text: sentences.single,
              style: sentences.single.length <= 60 ? bold : null,
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: bold),
        for (final sentence in sentences) _Bullet(_withoutEnd(sentence, ';')),
      ],
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('•  '),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

String _withoutEnd(String text, String end) =>
    text.endsWith(end) ? text.substring(0, text.length - end.length) : text;

String _capitalised(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

/// "Forecast rain for 2026-12-26" with the day as people say it. Only English
/// month names are known here, so other languages keep the date as it is.
String _readableDate(String label) {
  final match = RegExp(r'^(Forecast rain for )(\d{4}-\d{2}-\d{2})$')
      .firstMatch(label);
  final date = match == null ? null : DateTime.tryParse(match[2]!);
  if (date == null) return label;
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${match![1]}${days[date.weekday - 1]} ${date.day} '
      '${months[date.month - 1]}';
}
