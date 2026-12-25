// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// An answer in free text, such as one the cloud wrote, that the farmer can
/// select and copy. The cloud marks an important amount as `**amount**`, a Latin
/// name as `*name*`, a list with `- ` and the end of the answer with `---`. What
/// follows that, and each source, is small.
class AnswerText extends StatelessWidget {
  const AnswerText(this.text, {super.key});

  final String text;

  static final _mark = RegExp(r'\*\*([^*\n]+)\*\*|\*([^*\s][^*\n]*)\*');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    var ended = false;
    final blocks = <Widget>[];
    for (final line in text.split('\n')) {
      if (line.trim() == '---') {
        ended = true;
        blocks.add(const Divider());
        continue;
      }
      if (line.trim().isEmpty) {
        blocks.add(const SizedBox(height: 8));
        continue;
      }
      final style = ended || line.startsWith('Source: ') ? small : null;
      blocks.add(
        line.startsWith('- ')
            ? Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: style),
                    Expanded(child: _words(line.substring(2), style)),
                  ],
                ),
              )
            : _words(line, style),
      );
    }
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: blocks,
      ),
    );
  }

  Widget _words(String line, TextStyle? style) {
    final spans = <TextSpan>[];
    var end = 0;
    for (final match in _mark.allMatches(line)) {
      spans
        ..add(TextSpan(text: line.substring(end, match.start)))
        ..add(
          TextSpan(
            text: match[1] ?? match[2],
            style: match[1] == null
                ? const TextStyle(fontStyle: FontStyle.italic)
                : const TextStyle(fontWeight: FontWeight.bold),
          ),
        );
      end = match.end;
    }
    spans.add(TextSpan(text: line.substring(end)));
    return Text.rich(TextSpan(children: spans), style: style);
  }
}
