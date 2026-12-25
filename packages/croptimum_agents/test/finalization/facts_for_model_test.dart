import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:test/test.dart';

String read(
  List<String> byTask, {
  List<String> doses = const [],
  String question = 'Why?',
  int maxLength = maxModelFacts,
}) => factsForModel(
  question: question,
  byTask: byTask,
  doseLines: doses,
  maxLength: maxLength,
);

void main() {
  const line = 'Goodfarm 10% WP: 20 g in 16 L';

  test('the model does not read sources or products', () {
    final facts = read(
      [
        'Cause: a fungus.\nProducts listed (showing 1 of 3):\n- $line\n'
            'Source: Guide (2026-08-25).',
        'Forecast rain for 2026-08-26: 0 mm.',
      ],
      doses: [line],
    );

    expect(
      facts,
      'Cause: a fungus.\nForecast rain for 2026-08-26: 0 mm.\n$productsBelow',
    );
  });

  test('the model still reads that a spray does not act on the virus', () {
    final facts = read(
      [
        'These act on the insect that spreads X, not on the virus. Products '
            'the Department of Agriculture lists (showing 3 of 9):\n- $line',
      ],
      doses: [line],
    );

    expect(facts, startsWith('These act on the insect that spreads X, not on'));
    expect(facts, isNot(contains('showing')));
  });

  test('fertilizer amounts are not called products', () {
    const step = 'Basal: urea 50 kg per hectare.';
    expect(
      read(['Official amounts for maize:\n- $step'], doses: [step]),
      amountsBelow,
    );
  });

  group('facts that are too long', () {
    final symptoms = [
      for (var i = 0; i < 12; i++) 'Sign number $i shows on the plant.',
    ].join(' ');
    final guide =
        'Guidance for Maize rot:\nSymptoms: $symptoms\nCause: Fusarium spp\n'
        'Farm practices: Keep the beds clean. Provide good drainage. '
        'Rotate the crop.';
    const weather = 'Forecast rain for 2026-08-26: 12.3 mm.';

    test('keep what the question asks about, whole and in order', () {
      final facts = read(
        [guide, weather],
        question: 'Can I leave water standing with maize rot?',
        maxLength: 300,
      );

      expect(facts.length, lessThanOrEqualTo(300));
      expect(facts, startsWith('Guidance for Maize rot:\nSymptoms: Sign'));
      expect(facts, contains('Provide good drainage.'));
      expect(facts, contains('Cause: Fusarium spp'));
      expect(facts, endsWith(weather));
      expect(facts, contains('…'));
      final source = '$guide\n$weather';
      for (final sentence in facts.split(RegExp(r'(?<=\.)…?\s|\n'))) {
        expect(source, contains(sentence.replaceAll('…', '')));
      }
    });

    test('give a long finding no room that another one needs', () {
      final other = guide.replaceAll('Maize rot', 'Onion rust');
      final facts = read([guide, other], maxLength: 500);

      expect(facts.length, lessThanOrEqualTo(500));
      expect(facts, contains('Maize rot'));
      expect(facts, contains('Onion rust'));
    });

    test('are left as they are when they fit', () {
      expect(read([guide, weather]), '$guide\n$weather');
    });
  });

  test('the training packs shorten facts in the same way', () {
    final cases = jsonDecode(
      File('test/finalization/picked_facts.json').readAsStringSync(),
    ) as List;
    expect(cases, isNotEmpty);
    for (final item in cases.cast<Map<String, Object?>>()) {
      expect(
        pickFacts(item['question']! as String, [
          for (final task in item['tasks']! as List)
            (task as List).cast<String>(),
        ], item['max']! as int),
        item['picked'],
      );
    }
  });
}
