import 'package:croptimum_mobile/features/assistant/answer_text.dart';
// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a marked amount is bold and nothing else changes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(
          child: AnswerText('Mix **32 g per 16 L** of water. 2 * 3'),
        ),
      ),
    );

    final span = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .textSpan!;
    expect(span.toPlainText(), 'Mix 32 g per 16 L of water. 2 * 3');
    final bold = span.children!.whereType<TextSpan>().where(
      (part) => part.style?.fontWeight == FontWeight.bold,
    );
    expect(bold.single.text, '32 g per 16 L');
  });
}
