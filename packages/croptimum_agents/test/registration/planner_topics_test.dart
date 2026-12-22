import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:test/test.dart';

void main() {
  test('every operation has a topic, or a known reason not to', () {
    final reachable = {
      for (final topic in plannerTopics)
        for (final operation in topic.operations) operation.id,
    };
    final registered = {
      weatherForecastSpec.id,
      pestIdentifySpec.id,
      pestLookupSpec.id,
      soilFertilizerSpec.id,
      soilProfileSpec.id,
      soilTestSpec.id,
      soilGuidanceSpec.id,
    };
    // No turn input carries a pest name or a soil test yet.
    expect(registered.difference(reachable), {
      pestLookupSpec.id,
      soilTestSpec.id,
    });
    expect(reachable.difference(registered), isEmpty);
  });

  test('every topic has a unique name and an example', () {
    final names = plannerTopics.map((topic) => topic.name).toList();
    expect(names.toSet(), hasLength(names.length));
    expect(plannerTopics.every((topic) => topic.examples.isNotEmpty), isTrue);
  });

  test('soil questions reach the operation their words ask for', () {
    final soil = plannerTopics.singleWhere((topic) => topic.name == 'soil');
    String operation(String question) => soil.operations
        .firstWhere((candidate) => candidate.matches(question))
        .id
        .value;
    expect(operation('How much Urea for maize?'), 'soil.fertilizer');
    expect(operation('What kind of soil is in Matale?'), 'soil.profile');
    expect(operation('How do I make compost?'), 'soil.guidance');
  });

  test('the trained choices are exactly those the adapter was measured with', () {
    // A changed word, name or position needs a new measurement or adapter.
    expect(
      [
        for (final choice in trainedPlannerChoices)
          (
            '${choice.name}: ${choice.description}',
            choice.operations.map((operation) => operation.id.value).join(),
          ),
      ],
      [
        (
          'weather: rain, heat, wind, seasons, and what to do on the farm '
              'given the weather',
          'weather.forecast',
        ),
        (
          'pest: insects, worms, mites, snails and rats that damage plants or '
              'stored crops',
          'pest.identify',
        ),
        (
          'disease: spots, rot, wilting, mould or virus on plants, and '
              'fungicide',
          '',
        ),
        (
          'soilfertilizer: which fertilizer to use, how much, and when to '
              'apply it',
          'soil.fertilizer',
        ),
        ('soilprofile: the soil type of a place or area', 'soil.profile'),
        (
          'soiltest: how to take a soil test and what its results mean',
          'soil.test',
        ),
        (
          'soilguidance: compost, soil care, acidity and signs of missing '
              'nutrients',
          'soil.guidance',
        ),
        ('price: market prices and selling', ''),
        ('support: subsidies, loans, insurance and government offices', ''),
        ('growing: watering, varieties, planting, harvesting and storage', ''),
      ],
    );
  });
}
