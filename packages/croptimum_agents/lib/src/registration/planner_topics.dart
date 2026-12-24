import 'dart:math';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../disease/disease_agent_registration.dart';
import '../disease/disease_finding.dart';
import '../pest/pest_finding.dart';
import '../pest/pest_registration.dart';
import '../soil/soil_finding.dart';
import '../soil/soil_registration.dart';
import '../weather/constants.dart';
import '../weather/weather_registration.dart';

/// What a farmer's message can be about, for the topic Planner.
///
/// It is the same whether or not an agent's data is on the phone, so the prompt
/// never changes; a topic whose operations are not in the turn's catalog
/// declines. `soil.test` and `pest.lookup` have no topic: they were added after
/// this prompt was measured, and only the whole-plan Planner chooses them. Here
/// a named pest still leads to `pest.identify`, which asks for a photo.
///
/// A 0.6B model is sensitive to this wording, to the examples and to their
/// order. Re-run the Planner evaluation after any change. Never copy an
/// evaluation question into the examples.
final plannerTopics = List<PlannerTopic>.unmodifiable([
  PlannerTopic(
    name: 'weather',
    description:
        'rain, heat, wind, seasons, and whether to spray, harvest or work '
        'outside given the weather',
    examples: ['Will the wind be strong on Wednesday?'],
    operations: const [TopicOperation(weatherForecastOperation)],
    keywords: weatherRoster['en']!.keywords,
  ),
  PlannerTopic(
    name: 'pest',
    description:
        'insects, worms, mites and other animals that damage plants or stored '
        'crops',
    examples: [
      'There are small flies under the leaves of my brinjal, about five per '
          'leaf. Should I do something?',
    ],
    operations: const [TopicOperation(pestIdentifyOperation)],
    keywords: pestRoster['en']!.keywords,
  ),
  PlannerTopic(
    name: 'disease',
    description: 'spots, rot, wilting, mould or virus on plants, and fungicide',
    examples: [
      'The stems of my papaya have white mould and the fruits drop off. How do '
          'I cure it?',
    ],
  ),
  PlannerTopic(
    name: 'soil',
    description:
        'fertilizer, urea, compost, soil tests, soil type and yellow leaves '
        'from lack of nutrients',
    examples: ['How many kilos of MOP does my brinjal need at flowering?'],
    operations: const [
      TopicOperation(
        soilFertilizerOperation,
        cues: ['fertili', 'urea', 'tsp', 'mop', 'npk', 'top dressing'],
      ),
      TopicOperation(
        soilProfileOperation,
        cues: ['soil type', 'type of soil', 'kind of soil', 'soil like'],
      ),
      TopicOperation(soilGuidanceOperation),
    ],
    keywords: soilRoster['en']!.keywords,
  ),
  PlannerTopic(
    name: 'price',
    description: 'market prices and selling',
    examples: ['What do they pay for a kilo of onions in Dambulla?'],
  ),
  PlannerTopic(
    name: 'support',
    description: 'subsidies, loans and government offices',
    examples: ['Can I get a loan for a water pump?'],
  ),
  PlannerTopic(
    name: 'growing',
    description: 'watering, varieties, planting, harvesting and storage',
    examples: ['How far apart should I plant chilli seedlings?'],
  ),
  PlannerTopic(
    name: 'other',
    description: 'emergencies and anything that is not about crops',
    examples: [
      'My phone charger is broken, what can I do?',
      'A man fell from a tractor and is bleeding!',
    ],
  ),
]);

/// [plannerTopics] for a turn whose Planner may use the [declared] operations:
/// with the disease agent installed, the `disease` topic leads to it. Names,
/// descriptions and examples, which make up the prompt, never change.
List<PlannerTopic> plannerTopicsFor(Iterable<OperationSpec> declared) {
  if (!declared.any((spec) => spec.id == diseaseLookupOperation)) {
    return plannerTopics;
  }
  return [
    for (final topic in plannerTopics)
      topic.name != 'disease'
          ? topic
          : PlannerTopic(
              name: topic.name,
              description: topic.description,
              examples: topic.examples,
              operations: const [
                TopicOperation(
                  diseaseIdentifyOperation,
                  cues: ['photo', 'picture', 'image'],
                ),
                TopicOperation(diseaseLookupOperation),
              ],
              keywords: diseaseRoster['en']!.keywords,
            ),
  ];
}

/// Subjects farmers ask about that no agent serves yet, for the trained
/// Planner. Choosing one declines, and the farmer is told the subject.
///
/// [position] is the line's index in the list; without one, the line goes to
/// the end. When an agent declares an operation with the same name, that
/// operation takes the line's place.
const _subjectsNoAgentServesYet =
    <({String name, String description, int? position})>[
      (
        name: 'disease',
        description:
            'spots, rot, wilting, mould or virus on plants, and fungicide',
        position: 2,
      ),
      (name: 'price', description: 'market prices and selling', position: null),
      (
        name: 'support',
        description: 'subsidies, loans, insurance and government offices',
        position: null,
      ),
      (
        name: 'growing',
        description: 'watering, varieties, planting, harvesting and storage',
        position: null,
      ),
    ];

/// The list the trained Planner's model chooses from: each of the [declared]
/// operations that has a planner label, in that order, and the subjects no
/// agent serves yet.
///
/// Pass every operation the app declares, not only those that can run now. The
/// list is then the same in every turn and at every launch.
List<PlannerTopic> trainedPlannerChoices(Iterable<OperationSpec> declared) {
  final operations = [
    for (final spec in declared)
      if (spec.plannerLabel case final label?)
        PlannerTopic(
          name: label.name,
          description: label.description,
          examples: const [],
          operations: [TopicOperation(spec.id)],
        ),
  ];
  final subjects = {for (final s in _subjectsNoAgentServesYet) s.name};
  final choices = [
    for (final choice in operations)
      if (!subjects.contains(choice.name)) choice,
  ];
  for (final subject in _subjectsNoAgentServesYet) {
    final served = operations.where((choice) => choice.name == subject.name);
    choices.insertAll(
      min(subject.position ?? choices.length, choices.length),
      served.isNotEmpty
          ? served
          : [
              PlannerTopic(
                name: subject.name,
                description: subject.description,
                examples: const [],
              ),
            ],
    );
  }
  return choices;
}
