import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart' show TaskState;
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/features/assistant/answer_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AnswerLine line(
  String key,
  String text, {
  String task = 't2',
  bool note = false,
}) => AnswerLine(taskId: task, text: text, key: key, isNote: note);

AssistantTask task(String id, String label) => AssistantTask(
  id: id,
  operation: '',
  label: label,
  state: TaskState.succeeded,
  summary: 'Done',
);

Future<void> show(WidgetTester tester, AnswerParts parts) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: AnswerSections(
          parts: parts,
          tasks: [task('t1', 'Weather'), task('t2', 'Disease')],
        ),
      ),
    ),
  ),
);

void main() {
  group('AnswerParts', () {
    final draft = Draft(
      text: 'Fact one.\nSource: Book.',
      language: 'en',
      templateVersion: '1',
      claims: [
        DraftClaim(
          id: 'c1',
          kind: ClaimKind.fact,
          start: 0,
          end: 9,
          taskIds: const ['t1'],
          messageKey: 'a',
        ),
        DraftClaim(
          id: 'c2',
          kind: ClaimKind.caveat,
          start: 10,
          end: 23,
          taskIds: const ['t1'],
          messageKey: 'b',
        ),
      ],
    );

    test('splits what the model wrote from the checked lines', () {
      final parts = AnswerParts.of('Yes.\n\n${draft.text}', draft)!;
      expect(parts.direct, 'Yes.');
      expect(parts.lines.map((l) => l.text), ['Fact one.', 'Source: Book.']);
      expect(parts.lines.map((l) => l.isNote), [false, true]);
    });

    test('has no direct answer when the facts stand alone', () {
      expect(AnswerParts.of(draft.text, draft)!.direct, isNull);
    });

    test('is not used for a text that is not exactly these facts', () {
      expect(AnswerParts.of('Yes.\n\nFact two.', draft), isNull);
      expect(AnswerParts.of(null, draft), isNull);
    });
  });

  testWidgets('shows a product with one line for each part', (tester) async {
    await show(
      tester,
      AnswerParts(
        direct: 'Use a listed product.',
        lines: [
          line('disease.guidance_intro', 'Guidance for Tomato late blight:'),
          line('disease.products', 'Products listed for it (showing 1 of 14):'),
          line(
            'disease.product',
            '- Mancozeb 75% WG: 32 g in 16 litres of water; '
                'wait 14 days before harvest.',
          ),
          line('disease.product_safety', 'Follow the label.', note: true),
          line('disease.source', 'Source: Book (2026).', note: true),
        ],
      ),
    );

    for (final text in [
      'Use a listed product.',
      'Disease',
      'Guidance for Tomato late blight',
      'Products listed for it',
      'Showing 1 of 14',
      'Mancozeb 75% WG',
      '32 g in 16 litres of water',
      'Wait 14 days before harvest',
      'Follow the label.',
      'Source: Book (2026).',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.byIcon(Icons.warning_amber), findsOneWidget);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Source: Book (2026).'), greaterThan(top('Follow the label.')));
  });

  testWidgets('shows a labelled guide text as a list', (tester) async {
    await show(
      tester,
      AnswerParts(
        direct: null,
        lines: [
          line(
            'disease.cultural_control',
            'Farm practices: Use healthy seeds. Improve drainage. '
                'Apply Trichoderma spp. and Pseudomonas fluorescens.',
          ),
        ],
      ),
    );

    expect(find.text('Farm practices'), findsOneWidget);
    expect(find.text('Use healthy seeds.'), findsOneWidget);
    expect(
      find.text('Apply Trichoderma spp. and Pseudomonas fluorescens.'),
      findsOneWidget,
    );
  });

  testWidgets('shows a forecast day in words, and any other line unchanged', (
    tester,
  ) async {
    await show(
      tester,
      AnswerParts(
        direct: null,
        lines: [
          line(
            'weather.rain',
            'Forecast rain for 2026-12-26: 4.6 mm.',
            task: 't1',
          ),
          line('new.kind', 'Something new', task: 't1'),
          line('note.new', 'A note on the place.', task: 'note', note: true),
        ],
      ),
    );

    expect(find.text('Forecast rain for Sat 26 Dec: 4.6 mm.'), findsOneWidget);
    expect(find.text('Something new'), findsOneWidget);
    expect(find.text('A note on the place.'), findsOneWidget);
  });
}
