import 'unsupported_answer.dart';

/// The most characters of facts the model reads. More facts make a 0.6B model
/// answer worse, and the training packs hold none longer.
const maxModelFacts = 1700;

/// Said instead of the products and amounts, which the model never reads.
const productsBelow =
    'Registered products, with amounts and waiting days, are listed for the '
    'farmer below the answer.';
const amountsBelow =
    'Official fertilizer amounts are listed for the farmer below the answer.';

/// The facts the model reads, from the checked facts of each task.
///
/// 1. Sources go, because it takes their dates for facts about the crop.
/// 2. Products and amounts go, because it must not name or change one. A
///    sentence says that the farmer reads them.
/// 3. When the rest is over [maxLength], whole sentences are left out (see
///    [_Task.pick]). The farmer still reads all of them below the answer.
///
/// [doseLines] are the lines of `doseLinesOf`.
String factsForModel({
  required String question,
  required List<String> byTask,
  required List<String> doseLines,
  int maxLength = maxModelFacts,
}) {
  var products = false;
  var amounts = false;
  final tasks = <List<String>>[];
  for (final facts in byTask) {
    final kept = <String>[];
    for (final line in facts.split('\n')) {
      if (_amountsHeading.hasMatch(line)) {
        amounts = true;
      } else if (doseLines.any(line.contains)) {
        products |= !amounts;
      } else if (!_notForModel.hasMatch(line)) {
        // Keeps what stands before the heading of the products, such as that
        // they act on the insect and not on the virus.
        products |= _productHeading.hasMatch(line);
        final rest = line.replaceFirst(_productHeading, '').trim();
        if (rest.isNotEmpty) kept.add(rest);
      }
    }
    if (kept.isNotEmpty) tasks.add(kept);
  }
  final below = [if (products) productsBelow, if (amounts) amountsBelow];
  final room = below.fold(maxLength, (left, line) => left - line.length - 1);
  return [...pickFacts(question, tasks, room), ...below].join('\n');
}

final _notForModel = RegExp(
  '^(?:Source: |An expert has not reviewed|Follow the product label|'
  'Forecast issued|Forecast time is unknown|More was found than fits)',
);
final _productHeading = RegExp(r'Products[^.]*\(showing \d+ of \d+\):$');
final _amountsHeading = RegExp(r'^Official amounts for .*:$');

/// The lines of [tasks] that fit in [maxLength] characters, in their order.
///
/// Every task gets an equal share, and what a short one leaves goes to the
/// others. Inside a share, whole sentences are taken in this order:
///
/// 1. headings, and lines without a label, such as a forecast or a doubt;
/// 2. sentences that share words or a topic with the question, most first;
/// 3. the first sentence of each label;
/// 4. the others, in their order.
///
/// A line that lost a sentence ends with `…`, as a shortened line always does.
/// The training packs hold a copy of this function in Python (`facts.py`).
List<String> pickFacts(
  String question,
  List<List<String>> tasks,
  int maxLength,
) {
  final read = [for (final lines in tasks) _Task(lines)];
  final whole = read.fold(-1, (sum, task) => sum + task.length + 1);
  if (whole <= maxLength) return [for (final lines in tasks) ...lines];

  var left = maxLength;
  var waiting = read.length;
  final shares = List.filled(read.length, 0);
  final shortFirst = [for (var i = 0; i < read.length; i++) i]
    ..sort((a, b) {
      final byLength = read[a].length.compareTo(read[b].length);
      return byLength != 0 ? byLength : a.compareTo(b);
    });
  for (final i in shortFirst) {
    final share = left ~/ waiting - 1;
    shares[i] = read[i].length < share ? read[i].length : share;
    left -= shares[i] + 1;
    waiting -= 1;
  }
  return [
    for (final (i, task) in read.indexed) ...task.pick(question, shares[i]),
  ];
}

/// The facts of one task, split into sentences.
final class _Task {
  _Task(this.lines)
    : length = lines.fold(-1, (sum, line) => sum + line.length + 1);

  final List<String> lines;
  final int length;

  List<String> pick(String question, int room) {
    if (length <= room) return lines;
    final asked = _words(question);
    final topics = [
      for (final topic in answerTopics)
        if (topic.hasMatch(question)) topic,
    ];
    final headings = _words(lines.where(_isHeading).join(' '));
    asked.removeAll(headings);

    final parts = <({int line, int at, String text, int rank, int score})>[];
    final labels = <String>[];
    for (final (i, line) in lines.indexed) {
      final label = _label.firstMatch(line)?[0] ?? '';
      labels.add(label);
      if (label.isEmpty) {
        parts.add((line: i, at: 0, text: line, rank: 0, score: 0));
        continue;
      }
      final sentences = line.substring(label.length).split(_sentence);
      for (final (at, text) in sentences.indexed) {
        final score =
            _words(text).intersection(asked).length +
            topics.where((topic) => topic.hasMatch(text)).length;
        final rank = score > 0
            ? 1
            : at == 0
            ? 2
            : 3;
        parts.add((line: i, at: at, text: text, rank: rank, score: score));
      }
    }
    final order = [for (var i = 0; i < parts.length; i++) i]
      ..sort((a, b) {
        final byRank = parts[a].rank.compareTo(parts[b].rank);
        if (byRank != 0) return byRank;
        final byScore = parts[b].score.compareTo(parts[a].score);
        return byScore != 0 ? byScore : a.compareTo(b);
      });

    final taken = <int>{};
    final opened = <int>{};
    var used = -1;
    for (final i in order) {
      final part = parts[i];
      // A new line costs its label, its line break and a possible `…`.
      final cost =
          part.text.length +
          1 +
          (opened.contains(part.line) ? 0 : labels[part.line].length + 1);
      if (used + cost > room) continue;
      used += cost;
      taken.add(i);
      opened.add(part.line);
    }

    final out = <String>[];
    for (final (line, label) in labels.indexed) {
      final here = [
        for (final (i, part) in parts.indexed)
          if (part.line == line) (taken: taken.contains(i), text: part.text),
      ];
      final kept = [
        for (final part in here)
          if (part.taken) part.text,
      ];
      if (kept.isEmpty) continue;
      final cut = kept.length < here.length && !kept.last.endsWith('…');
      out.add('$label${kept.join(' ')}${cut ? '…' : ''}');
    }
    return out;
  }
}

/// A sentence ends at `.`, `!`, `?`, `;` or `…` before a space.
final _sentence = RegExp(r'(?<=[.!?;…]) ');

/// The labels of the guide and of `findingLabels`.
final _label = RegExp(
  '^(?:Symptoms|Damage|Cause|When it spreads|Farm practices|Prevention|'
  'Resistant varieties|How to tell them apart): ',
);
bool _isHeading(String line) => line.endsWith(':');

/// The words of [text] that say something, each cut to five letters so that
/// "drains" and "drainage" are the same.
Set<String> _words(String text) => {
  for (final match in _word.allMatches(text.toLowerCase()))
    if (!_common.contains(match[0]))
      match[0]!.length > 5 ? match[0]!.substring(0, 5) : match[0]!,
};
final _word = RegExp('[a-z]{4,}');
const _common = {
  'about', 'after', 'also', 'because', 'been', 'before', 'could', 'does', //
  'from', 'good', 'have', 'help', 'into', 'more', 'most', 'much', 'need',
  'should', 'some', 'that', 'their', 'them', 'then', 'there', 'they', 'this',
  'very', 'want', 'what', 'when', 'which', 'will', 'with', 'would', 'your',
};
