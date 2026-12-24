import 'package:croptimum_agents/src/disease/disease_question.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import 'disease_support.dart';

void main() {
  Future<NamedDiseases> read(String question) {
    final knowledge = NamedDiseaseKnowledge();
    return readDiseaseNames(
      question,
      (topic) => knowledge.resolve(topic, Crop.tomato),
    );
  }

  group('finds a disease the question names:', () {
    for (final (question, id) in [
      ('How do I control early blight in tomato?', 'TOM_EARLY_BLIGHT'),
      ('What are the symptoms of Late Blight?', 'TOM_LATE_BLIGHT'),
      ('late blights on my tomatoes', 'TOM_LATE_BLIGHT'),
      ('My tomato has yellow leaf curl. What now?', 'TOM_YLCV'),
      ('What is TYLCV?', 'TOM_YLCV'),
      ('How do I stop tomato mosaic virus?', 'TOM_MOSAIC'),
      ('Is it Fusarium wilt?', 'TOM_FUSARIUM'),
      ('Tell me about septoria leaf spot', 'TOM_LEAF_SPOT'),
      ('How to treat leaf spot?', 'TOM_LEAF_SPOT'),
    ]) {
      test(question, () async {
        final named = await read(question);
        expect(named.subjects.map((s) => s.subjectId), [id]);
        expect(named.topic, isNotNull);
      });
    }
  });

  group('does not make up a name from:', () {
    for (final question in [
      'Why are the leaves of my tomato yellow?',
      'My tomato plants wilt at noon',
      'The leaves are spotted and the plants wilt',
      'There are brown spots on the leaves',
      'The fruits rot',
      'The leaves curl',
      'What disease is this?',
      'How do I control bacterial leaf spot?',
      'What is halo blight?',
      'It is not early blight',
      'Which fungicide should I use?',
      'no blight',
      '',
    ]) {
      test('"$question"', () async {
        final named = await read(question);
        expect(named.subjects, isEmpty);
        expect(named.topic, isNull);
      });
    }
  });

  test('two names, or one with several meanings, are left open', () async {
    final two = await read('Is it early blight or late blight?');
    expect(two.subjects.map((s) => s.subjectId), [
      'TOM_EARLY_BLIGHT',
      'TOM_LATE_BLIGHT',
    ]);
    expect(two.topic, isNull);

    final vague = await read('How do I cure blight?');
    expect(vague.subjects, hasLength(2));
    expect(vague.topic, isNull);
  });

  test('the part of the guidance follows the words of the question', () {
    for (final (question, aspect) in [
      ('What does early blight look like?', LookupAspect.symptoms),
      ('What are the symptoms of early blight?', LookupAspect.symptoms),
      ('Why does late blight happen?', LookupAspect.cause),
      ('How do I prevent early blight?', LookupAspect.prevention),
      ('How do I treat early blight?', LookupAspect.control),
      ('My tomato has early blight, what should I do?', LookupAspect.control),
      ('Which fungicide for early blight?', LookupAspect.control),
      ('Symptoms and control of early blight', LookupAspect.all),
      ('Tell me about early blight', LookupAspect.all),
    ]) {
      expect(diseaseAspect(question), aspect, reason: question);
    }
  });

  test('only the crops of the guide are known', () {
    expect(diseaseCrop('Tomatoes'), Crop.tomato);
    expect(diseaseCrop(' potato '), Crop.potato);
    expect(diseaseCrop('Bell-pepper'), Crop.capsicum);
    expect(diseaseCrop('malu miris'), Crop.capsicum);
    expect(diseaseCrop('sweet potato'), isNull);
    expect(diseaseCrop('chilli'), isNull);
  });
}
