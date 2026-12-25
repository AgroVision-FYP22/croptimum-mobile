// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// An answer the farmer can select and copy. The cloud marks an important
/// amount as `**amount**`; it is shown in bold, with no other change.
class AnswerText extends StatelessWidget {
  const AnswerText(this.text, {super.key});

  final String text;

  static final _bold = RegExp(r'\*\*([^*\n]+)\*\*');

  @override
  Widget build(BuildContext context) {
    final spans = <TextSpan>[];
    var end = 0;
    for (final match in _bold.allMatches(text)) {
      spans
        ..add(TextSpan(text: text.substring(end, match.start)))
        ..add(
          TextSpan(
            text: match.group(1),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        );
      end = match.end;
    }
    if (spans.isEmpty) return SelectableText(text);
    spans.add(TextSpan(text: text.substring(end)));
    return SelectableText.rich(TextSpan(children: spans));
  }
}
