import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/crop_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the Planner is offered weather and disease only', () {
    expect(
      [for (final spec in appOperations) spec.id.value],
      ['weather.forecast', 'disease.identify', 'disease.lookup'],
    );
    expect(
      {
        for (final registration in appRegistrations())
          for (final spec in registration.specs) spec.id.value,
      },
      {'weather.forecast'},
      reason: 'the disease agent needs its guidance',
    );
  });

  test('a crop given with the question is used instead of one in it', () async {
    final builder = TurnInputBuilder(
      dates: TurnDateReader(),
      locations: TurnLocationResolver(),
      cropNames: diseaseCropNames,
    );
    for (final question in [
      'What is wrong with this leaf?',
      'Is it the tomato or the potato?',
      'What is wrong with my tomato leaf?',
    ]) {
      final inputs = await builder.build(
        question: question,
        pickedCrop: 'capsicum',
      );
      expect(inputs.values[turnSlotCrop]?.value, 'capsicum');
      expect(inputs.versions, contains(turnSlotCrop));
      expect(inputs.readings, isNot(contains(turnSlotCrop)));
    }
  });

  group('without the soil pack, the crop is still read:', () {
    final builder = TurnInputBuilder(
      dates: TurnDateReader(),
      locations: TurnLocationResolver(),
      cropNames: diseaseCropNames,
    );
    for (final (question, crop) in [
      ('What is wrong with this tomato leaf?', 'tomato'),
      ('Check my potatoes please', 'potato'),
      ('Does this capsicum leaf have a disease?', 'capsicum'),
      ('My bell pepper leaf has spots', 'capsicum'),
      ('Is my mango tree sick?', null),
      ('What is wrong with my brinjal leaf?', 'brinjal'),
      ('My sweet potato leaf has spots', 'sweet potato'),
      ('Is it the tomato or the potato?', null),
    ]) {
      test(question, () async {
        final inputs = await builder.build(question: question);
        expect(inputs.values[turnSlotCrop]?.value, crop);
      });
    }
  });
}
