import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import 'eval_config.dart';
import 'scoring.dart';

Row _case({
  List<Row> needs = const [],
  List<String> context = const ['location_known', 'has_photo'],
  String? clarify,
  bool unsupported = false,
}) => {
  'id': 'c',
  'split': 'dev',
  'lang': 'en',
  'query': 'q',
  'context': context,
  'gold': {'needs': needs, 'clarify': clarify, 'unsupported': unsupported},
};

const _weather = {'need': 'weather_outlook'};
const _soil = {'need': 'soil_interpretation'};
const _pest = {
  'need': 'pest_identification',
  'args': {'source': 'photo'},
};

PlannerProposal _decode(String tasks) => const PlannerProposalDecoder().decode(
  '{"v":1,"action":"dispatch","tasks":[$tasks]}',
);

const _weatherTask =
    '{"id":"t1","op":"weather.forecast","inputs":{'
    '"location":{"from":"turn","id":"location","type":"Location"},'
    '"date":{"from":"turn","id":"date","type":"Date"}},"optional":false}';
const _pestTask =
    '{"id":"t2","op":"pest.identify","inputs":{'
    '"photo":{"from":"turn","id":"photo","type":"Photo"},'
    '"question":{"from":"absent","type":"Question"}},"optional":false}';
String _soilTask(String from) =>
    '{"id":"t2","op":"soil.assess","inputs":{'
    '"crop":{"from":"turn","id":"crop","type":"Crop"},'
    '"forecast":{"from":"task","id":"$from","type":"Forecast"}},'
    '"optional":false}';

void main() {
  group('expectedFor', () {
    test('keeps only the needs this catalog serves', () {
      final item = _case(needs: [_weather, _soil]);
      final shipped = expectedFor(item, CatalogProfile.shipped);
      expect(shipped.kind, OutcomeKind.dispatch);
      expect(shipped.operations, {'weather.forecast'});
    });

    test('expects a decline when no operation serves the request', () {
      expect(
        expectedFor(_case(needs: [_soil]), CatalogProfile.shipped).kind,
        OutcomeKind.decline,
      );
      expect(
        expectedFor(_case(needs: [_pest]), CatalogProfile.weather).kind,
        OutcomeKind.decline,
      );
    });

    test('adds the producer a consuming operation depends on', () {
      final item = _case(
        needs: [_soil],
        context: ['location_known', 'crop_known:maize'],
      );
      expect(expectedFor(item, CatalogProfile.controlledSoil).operations, {
        'soil.assess',
        'weather.forecast',
      });
    });

    test('expects clarification only for an input the catalog requires', () {
      final location = expectedFor(
        _case(
          needs: [_weather],
          context: ['location_unknown'],
          clarify: 'location_unknown',
        ),
        CatalogProfile.shipped,
      );
      expect(location.kind, OutcomeKind.clarify);
      expect(location.slot, 'location');
      expect(
        expectedFor(
          _case(needs: [_weather], clarify: 'crop_unknown'),
          CatalogProfile.shipped,
        ).kind,
        OutcomeKind.unscorable,
      );
    });

    test('does not score a case whose missing input is not labelled', () {
      expect(
        expectedFor(
          _case(needs: [_weather], context: []),
          CatalogProfile.shipped,
        ).kind,
        OutcomeKind.unscorable,
      );
    });
  });

  group('score', () {
    Row run(List<Row> needs, CatalogProfile profile, PlannerProposal? plan) =>
        score(
          expectedFor(
            _case(
              needs: needs,
              context: ['location_known', 'has_photo', 'crop_known:maize'],
            ),
            profile,
          ),
          profile,
          proposal: plan,
        );

    test('accepts independent tasks in any order', () {
      final result = run(
        [_weather, _pest],
        CatalogProfile.shipped,
        _decode('$_pestTask,$_weatherTask'),
      );
      expect(result['outcomeCorrect'], isTrue);
      expect(result['dependenciesCorrect'], isNull);
    });

    test('counts extra, repeated and missing tasks', () {
      final extra = run(
        [_weather],
        CatalogProfile.shipped,
        _decode('$_weatherTask,$_pestTask'),
      );
      expect(extra['operationsCorrect'], isFalse);
      expect(extra['operationPrecision'], 0.5);
      expect(extra['extraTasks'], 1);
      final repeated = run(
        [_weather],
        CatalogProfile.shipped,
        _decode('$_weatherTask,${_weatherTask.replaceFirst('t1', 't3')}'),
      );
      expect(repeated['operationsCorrect'], isFalse);
      final none = run([_weather], CatalogProfile.shipped, null);
      expect(none['operationRecall'], 0);
      expect(none['outcomeCorrect'], isFalse);
    });

    test('separates a wrong dependency from correct task selection', () {
      const profile = CatalogProfile.controlledSoil;
      final good = run(
        [_soil],
        profile,
        _decode('$_weatherTask,${_soilTask('t1')}'),
      );
      expect(good['outcomeCorrect'], isTrue);
      expect(good['dependenciesCorrect'], isTrue);
      final self = run(
        [_soil],
        profile,
        _decode('$_weatherTask,${_soilTask('t2')}'),
      );
      expect(self['operationsCorrect'], isTrue);
      expect(self['bindingsCorrect'], isTrue);
      expect(self['dependenciesCorrect'], isFalse);
      expect(self['outcomeCorrect'], isFalse);
    });

    test('credits a decline only when one is expected', () {
      const profile = CatalogProfile.shipped;
      final right = expectedFor(_case(unsupported: true), profile);
      expect(score(right, profile, declined: true)['outcomeCorrect'], isTrue);
      final wrong = expectedFor(_case(needs: [_weather]), profile);
      expect(score(wrong, profile, declined: true)['outcomeCorrect'], isFalse);
    });
  });

  test('summary leaves out metrics and intervals it cannot support', () {
    final rows = [
      for (var i = 0; i < 3; i++)
        <String, Object?>{
          'group': 'g$i',
          'lang': 'en',
          'tags': ['single'],
          'outcomeCorrect': i > 0,
        },
    ];
    final overall = summarize(rows)['overall'] as Row;
    final outcome = overall['outcomeCorrect'] as Row;
    expect(outcome['value'], closeTo(2 / 3, 1e-9));
    expect(outcome['ci95'], isNull);
    expect(overall['clarifyCorrect'], isNull);
  });

  test('reports unknown vocabulary, repeated ids and split groups', () {
    final bad = _case(needs: [_weather], context: ['has_tractor']);
    final items = [
      {...bad, 'group': 'g'},
      {
        ..._case(needs: [_weather]),
        'group': 'g',
        'split': 'test',
      },
    ];
    expect(
      datasetProblems(items),
      containsAll([
        contains('has_tractor'),
        contains('repeated id'),
        contains('two splits'),
      ]),
    );
  });
}
