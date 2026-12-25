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

    final span =
        tester.widget<RichText>(find.byType(RichText)).text as TextSpan;
    expect(span.toPlainText(), 'Mix 32 g per 16 L of water. 2 * 3');
    final bold = <String?>[];
    span.visitChildren((part) {
      if (part.style?.fontWeight == FontWeight.bold) {
        bold.add((part as TextSpan).text);
      }
      return true;
    });
    expect(bold, ['32 g per 16 L']);
  });

  testWidgets('a cloud answer shows its list, names and end without marks', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(
          child: AnswerText(
            'Caused by *Alternaria solani*.\n\n- Use healthy seeds.\n\n---\n'
            'Source: Book',
          ),
        ),
      ),
    );

    expect(find.text('Caused by Alternaria solani.'), findsOneWidget);
    expect(find.text('Use healthy seeds.'), findsOneWidget);
    expect(find.text('Source: Book'), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
    expect(find.textContaining('---'), findsNothing);
  });
}
