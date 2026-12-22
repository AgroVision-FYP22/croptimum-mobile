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

  test('the trained topics are exactly those of the adapter', () {
    // Fixed by the training data. A changed word needs a new adapter.
    expect(
      [for (final t in trainedPlannerTopics) '${t.name}: ${t.description}'],
      [
        'weather: rain, heat, wind, seasons, and what to do on the farm given '
            'the weather',
        'pest: insects, worms, mites, snails and rats that damage plants or '
            'stored crops',
        'disease: spots, rot, wilting, mould or virus on plants, and fungicide',
        'soil: fertilizer, compost, soil tests, soil type and signs of missing '
            'nutrients',
        'price: market prices and selling',
        'support: subsidies, loans, insurance and government offices',
        'growing: watering, varieties, planting, harvesting and storage',
      ],
    );
    for (final topic in trainedPlannerTopics) {
      final today = plannerTopics.singleWhere((t) => t.name == topic.name);
      expect(topic.operations, today.operations, reason: topic.name);
    }
  });
}
