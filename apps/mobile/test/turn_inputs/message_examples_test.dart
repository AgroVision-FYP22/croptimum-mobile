import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_soil_knowledge.dart';

/// Whole messages, written for this test and not taken from any evaluation
/// set, with the line of inputs the Planner is shown for each. Today is Friday
/// 18 December 2026.
void main() {
  final builder = TurnInputBuilder(
    dates: TurnDateReader(clock: () => DateTime.utc(2026, 12, 18, 6)),
    locations: TurnLocationResolver(),
    soil: CropNamesOnly(),
  );
  final prompt = WholePlanPrompt(declaredOperations);

  Future<(TurnInputs, String)> read(String message) async {
    final inputs = await builder.build(question: message);
    final shown = prompt
        .input(inputs.planningInputs, message)
        .split('\n')
        .first
        .replaceFirst('INPUTS: question:Question', '')
        .replaceFirst(', ', '');
    return (inputs, shown);
  }

  const conditions = 'fertilizer_conditions:FertilizerConditions';
  final examples = <String, String>{
    'Is Saturday dry enough in Matale to dry my chillies?':
        'location:Location "Matale", date:Date "Saturday", '
        'crop:Crop "chillies", $conditions',
    'We plan to transplant in 3 days near Embilipitiya, is heavy rain coming?':
        'location:Location "Embilipitiya", date:Date "in 3 days", $conditions',
    'Will this weekend be wet in Jaffna?':
        'location:Location "Jaffna", date:Date "this weekend", $conditions',
    'Can I spray in Kandy on Tuesday?':
        'location:Location "Kandy", date:Date "on Tuesday", $conditions',
    'How is next week looking in Galle?':
        'location:Location "Galle", $conditions',
    'Thrips are curling my onion leaves, what now?':
        'date:Date, crop:Crop "onion", pest_name:PestName "Thrips"',
    'BPH everywhere in the paddy, and rain is due tomorrow':
        'date:Date "tomorrow", crop:Crop "paddy", pest_name:PestName "BPH"',
    'Chilli thrips on my okra':
        'date:Date, crop:Crop "okra", pest_name:PestName "Chilli thrips"',
    'Chilli thrips again':
        'date:Date, crop:Crop "Chilli", pest_name:PestName "Chilli thrips"',
    'How much urea for my brinjol?': 'date:Date, crop:Crop "brinjol"',
    // More than one: left empty, so the farmer is asked.
    'Rain in Matara and Hambantota tomorrow?': 'date:Date "tomorrow"',
    'Will Ella or Badulla get rain tomorrow?':
        'date:Date "tomorrow", $conditions',
    'Fertilizer for tomato and brinjal please': 'date:Date',
    'Fertilizer for maize and my paddy field': 'date:Date',
    'Fertilizer for my paddy field and maize': 'date:Date',
    'Are these thrips or mealybugs?': 'date:Date',
    // One, although two are named.
    'Rain in Ella, Badulla tomorrow?':
        'location:Location "Ella", date:Date "tomorrow", $conditions',
    'I grow maize in my paddy field, how much TSP?':
        'date:Date, crop:Crop "maize", $conditions "paddy field"',
  };
  examples.forEach((message, expected) {
    test('"$message"', () async => expect((await read(message)).$2, expected));
  });

  test('why something was left out is known', () async {
    final (places, _) = await read('Will Ella or Badulla get rain?');
    expect(places.locationProblem, LocationProblem.ambiguousPlace);
    final (week, _) = await read('How is next week looking in Galle?');
    expect(week.dateProblem, DateProblem.ambiguous);
  });

  test('a range is noted, and a picked day has no words', () async {
    final (weekend, _) = await read('Will this weekend be wet in Jaffna?');
    expect(weekend.values[turnSlotDate]!.value, '2026-12-19');
    expect(weekend.notes, contains(noteOneDayCovered));

    final picked = await builder.build(
      question: 'Rain tomorrow?',
      pickedDate: '2026-12-24',
    );
    PlanningInput date(TurnInputs inputs) =>
        inputs.planningInputs.firstWhere((slot) => slot.name == turnSlotDate);
    expect(date(picked).present, isTrue);
    expect(date(picked).sourceText, isNull);
    final sinhala = await builder.build(question: 'හෙට වැස්සද');
    expect(sinhala.values[turnSlotDate]!.value, '2026-12-19');
    expect(date(sinhala).sourceText, isNull);
  });

  test('a pest fills its slot with the name the pack knows', () async {
    final (inputs, _) = await read('BPH in my field');
    expect(inputs.values[turnSlotPestName]!.type, pestNameValueType);
    expect(inputs.values[turnSlotPestName]!.value, 'brown plant hopper');
    expect(inputs.versions, contains(turnSlotPestName));
  });
}
