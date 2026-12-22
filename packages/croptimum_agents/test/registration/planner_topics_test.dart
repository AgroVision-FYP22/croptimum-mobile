import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../soil/soil_support.dart';
import '../support/weather_support.dart';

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
        for (final choice in trainedPlannerChoices(declaredOperations))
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

  group('the trained choices', () {
    OperationSpec labelled(String id, String name, [String text = 'x']) =>
        OperationSpec(
          id: OperationId(id),
          summary: id,
          inputs: const [],
          outputType: const ValueType('Thing'),
          contractVersion: 1,
          plannerLabel: PlannerLabel(name: name, description: text),
        );
    List<String> names(Iterable<OperationSpec> declared) => [
      for (final choice in trainedPlannerChoices(declared)) choice.name,
    ];

    test('list a new operation after the others, before the last subjects', () {
      expect(names([...declaredOperations, labelled('water.plan', 'water')]), [
        'weather',
        'pest',
        'disease',
        'soilfertilizer',
        'soilprofile',
        'soiltest',
        'soilguidance',
        'water',
        'price',
        'support',
        'growing',
      ]);
    });

    test('let an operation replace the subject of its name, in place', () {
      final before = names(declaredOperations);
      final declared = [
        ...declaredOperations,
        labelled('disease.identify', 'disease', 'leaf photos'),
        labelled('market.price', 'price'),
      ];
      expect(names(declared), before);
      final disease = trainedPlannerChoices(declared)[2];
      expect(disease.description, 'leaf photos');
      expect(disease.operations.single.id.value, 'disease.identify');
    });

    test('keep a repeated name, so that the prompt rejects it', () {
      expect(names([labelled('a.b', 'disease'), labelled('c.d', 'disease')]), [
        'disease',
        'disease',
        'price',
        'support',
        'growing',
      ]);
    });

    test('need one lower-case word and a description', () {
      for (final (name, text) in [
        ('Two words', 'x'),
        ('', 'x'),
        ('fine', ' '),
      ]) {
        expect(
          () => trainedPlannerChoices([labelled('a.b', name, text)]),
          throwsArgumentError,
        );
      }
    });

    test('cover every operation an installed agent registers', () {
      final registered = defaultRegistrations(
        weather: workerFor(FakeHttp()),
        soilKnowledge: FakeSoilKnowledge(),
        soilMap: FakeSoilMap(),
      ).expand((registration) => registration.specs);
      expect(declaredOperations, containsAll(registered));
    });
  });
}
