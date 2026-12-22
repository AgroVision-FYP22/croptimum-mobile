import 'package:croptimum_contracts/croptimum_contracts.dart';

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
/// declines. `soil.test` and `pest.lookup` have no topic, because no turn input
/// carries a soil test or a pest name yet.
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

/// The topics the Planner's LoRA adapter was trained on, for
/// `TrainedTopicSlmPlanner`. Names, descriptions and order are fixed by the
/// training data. The operations are those of [plannerTopics].
final trainedPlannerTopics = List<PlannerTopic>.unmodifiable([
  for (final MapEntry(key: name, value: description) in const {
    'weather':
        'rain, heat, wind, seasons, and what to do on the farm given the '
        'weather',
    'pest':
        'insects, worms, mites, snails and rats that damage plants or '
        'stored crops',
    'disease': 'spots, rot, wilting, mould or virus on plants, and fungicide',
    'soil':
        'fertilizer, compost, soil tests, soil type and signs of missing '
        'nutrients',
    'price': 'market prices and selling',
    'support': 'subsidies, loans, insurance and government offices',
    'growing': 'watering, varieties, planting, harvesting and storage',
  }.entries)
    PlannerTopic(
      name: name,
      description: description,
      examples: const [],
      operations: plannerTopics
          .singleWhere((topic) => topic.name == name)
          .operations,
    ),
]);
