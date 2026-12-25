import 'dart:convert';
import 'dart:io';

import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

final _source = File('config/cost_policy.v1.json').readAsStringSync();
final _config = CostPolicyConfig.parse(_source);

const _ownedByPhone = {
  StartChoice.phonePlan,
  StartChoice.phoneOnly,
  StartChoice.cloudPlan,
};

T _byKey<T>(Iterable<T> values, String Function(T) key, Object? wanted) =>
    values.singleWhere((value) => key(value) == wanted);

StepPlace _place(Object? key) => _byKey(StepPlace.values, (p) => p.key, key);
TurnStep _step(Object? key) => _byKey(TurnStep.values, (s) => s.key, key);

Set<TurnStep> _whereTrue(Object? json) => {
  for (final MapEntry(:key, :value) in (json! as Map<String, Object?>).entries)
    if (value == true) _step(key),
};

TurnSituation _situation(Map<String, Object?> json) {
  double number(String key) => (json[key]! as num).toDouble();
  final done = json['done']! as Map<String, Object?>;
  return TurnSituation(
    kind: _byKey(TopicKind.values, (k) => k.key, json['kind']),
    looksHard: json['hard_flag']! as bool,
    phoneModelAllowed: json['slm_ok']! as bool,
    linkUp: json['link_up']! as bool,
    roundTripSeconds: number('rtt'),
    uploadMbps: number('mbps'),
    photoBytes: number('photo_bytes'),
    heatFactor: number('thermal'),
    coldRoles: _whereTrue(json['cold']),
    elapsedSeconds: number('t'),
    drops: json['recent_drops']! as int,
    startedOffline: json['started_down']! as bool,
    plannedBy: done['P'] == null ? null : _place(done['P']),
    reported: _whereTrue(json['reported']),
    planFailed: json['plan_failed']! as bool,
    hybrid: json['mode'] == null || json['mode'] == 'hybrid',
  );
}

/// A normal phone with a good link.
TurnSituation _normal({
  TopicKind kind = TopicKind.weather,
  bool looksHard = false,
  bool phoneModelAllowed = true,
  bool linkUp = true,
  bool hybrid = true,
  Set<TurnStep> reported = const {},
}) => TurnSituation(
  kind: kind,
  looksHard: looksHard,
  phoneModelAllowed: phoneModelAllowed,
  linkUp: linkUp,
  roundTripSeconds: 0.12,
  uploadMbps: 1.4,
  reported: reported,
  hybrid: hybrid,
);

void main() {
  group('agrees with the Python copy', () {
    final cases = (jsonDecode(
      File('test/fixtures/cost_policy_cases.json').readAsStringSync(),
    ) as List).cast<Map<String, Object?>>();

    for (final (i, item) in cases.indexed) {
      test('case $i: ${item['step']}', () {
        final policy = CostPolicy(_config, LinkHistory.fromJson(item['link']));
        final x = _situation(item['turn']! as Map<String, Object?>);
        final answer = item['answer'];
        expect(policy.chanceHard(x), closeTo(item['pHard']! as num, 1e-9));
        switch (item['step']) {
          case 'start':
            final scores = item['scores']! as Map<String, Object?>;
            final costs = policy.startCosts(x);
            expect({for (final choice in costs.keys) choice.key}, scores.keys);
            for (final MapEntry(key: choice, value: cost) in costs.entries) {
              expect(cost, closeTo(scores[choice.key]! as num, 1e-6));
            }
            String? key(Object? pair) => (pair as List?)?.join('/');
            expect(policy.start(x)?.key, key(answer));
            expect(
              policy.start(x, allowed: _ownedByPhone)?.key,
              key(item['answerNoCloudTurn']),
            );
            expect(
              policy
                  .start(
                    x,
                    allowed: const {
                      StartChoice.phonePlan,
                      StartChoice.phoneOnly,
                    },
                  )
                  ?.key,
              key(item['answerNoCloudPlan']),
            );
          case 'specialists':
            expect({
              for (final MapEntry(:key, :value)
                  in policy.specialists(x).entries)
                key.key: value.key,
            }, answer);
          case 'answer':
            expect(policy.answer(x).key, answer);
          case 'after_lost_call':
            expect(
              policy.waitsForLink(x, _step(item['agent'])) ? 'WAIT' : 'L',
              answer,
            );
          default:
            fail('Unknown step');
        }
      });
    }

    test('and the cases reach every kind of answer', () {
      Set<Object?> answers(String step) => {
        for (final item in cases)
          if (item['step'] == step) '${item['answer']}',
      };
      expect(answers('answer'), {'L', 'C', 'T'});
      expect(answers('after_lost_call'), {'WAIT', 'L'});
      expect(answers('start'), {
        '[cloud, C]',
        '[mobile, L]',
        '[hybrid, C]',
        '[hybrid, L]',
      });
    });
  });

  group('limits the caller sets', () {
    final policy = CostPolicy(_config, LinkHistory());

    test('nothing is chosen when nothing is allowed', () {
      expect(policy.start(_normal(), allowed: const {}), isNull);
    });

    test('without the phone model only cloud planning is left', () {
      final x = _normal(phoneModelAllowed: false);
      expect(policy.startCosts(x).keys, {
        StartChoice.cloudTurn,
        StartChoice.cloudPlan,
      });
      expect(policy.start(x, allowed: const {StartChoice.phonePlan}), isNull);
    });

    test('a turn that is not hybrid uses no cloud step', () {
      for (final kind in TopicKind.values) {
        for (final looksHard in [false, true]) {
          final x = _normal(kind: kind, looksHard: looksHard, hybrid: false);
          expect(policy.specialists(x).values.toSet(), {StepPlace.phone});
          expect(policy.answer(x), isNot(StepPlace.cloud));
        }
      }
    });

    test('and shows the checked facts without a phone model', () {
      expect(
        policy.answer(_normal(phoneModelAllowed: false, hybrid: false)),
        StepPlace.facts,
      );
    });

    test('a hard weather question leaves the phone, an easy one stays', () {
      StepPlace? weather({required bool looksHard}) =>
          policy.specialists(_normal(looksHard: looksHard))[TurnStep.weather];
      expect(weather(looksHard: false), StepPlace.phone);
      expect(weather(looksHard: true), StepPlace.cloud);
    });
  });

  test('a phone worker runs again only if it reported and the link is up', () {
    final policy = CostPolicy(_config, LinkHistory());
    bool again(TurnSituation x) => policy.runsAgainInCloud(x, TurnStep.weather);
    const reported = {TurnStep.weather};
    expect(again(_normal(reported: reported)), isTrue);
    expect(again(_normal()), isFalse);
    expect(again(_normal(reported: const {TurnStep.disease})), isFalse);
    expect(again(_normal(reported: reported, linkUp: false)), isFalse);
    expect(again(_normal(reported: reported, hybrid: false)), isFalse);
  });

  group('link history', () {
    test('keeps each band apart and survives storage', () {
      final history = LinkHistory()
        ..add(mbps: 0.3, drops: 2, seconds: 12, startedOffline: false)
        ..add(mbps: 0.3, drops: 0, seconds: 0, startedOffline: true)
        ..add(mbps: 5, drops: 1, seconds: 4, startedOffline: false);
      final read = LinkHistory.fromJson(jsonDecode(jsonEncode(history)));
      expect(read.at(0.54), (
        drops: 2.0,
        seconds: 12.0,
        questions: 2.0,
        startedOffline: 1.0,
      ));
      expect(read.at(0.55).questions, 0);
      expect(read.at(1.1).drops, 1);
    });

    test('refuses a damaged record', () {
      for (final bad in [
        null,
        <Object?>[],
        [
          [0, 0, 0],
          [0, 0, 0, 0],
          [0, 0, 0, 0],
        ],
        [
          [0, 0, 0, -1],
          [0, 0, 0, 0],
          [0, 0, 0, 0],
        ],
      ]) {
        expect(() => LinkHistory.fromJson(bad), throwsFormatException);
      }
    });

    test('a link that drops often makes the cloud dearer', () {
      final bad = LinkHistory()
        ..add(mbps: 1.4, drops: 20, seconds: 100, startedOffline: false);
      expect(
        CostPolicy(_config, bad).startCosts(_normal())[StartChoice.cloudPlan],
        greaterThan(
          CostPolicy(
            _config,
            LinkHistory(),
          ).startCosts(_normal())[StartChoice.cloudPlan]!,
        ),
      );
    });
  });

  group('a step that may not go to the cloud', () {
    final policy = CostPolicy(_config, LinkHistory());

    test('is placed on the phone, alone or beside another', () {
      expect(
        policy.specialists(
          _normal(looksHard: true),
          phoneOnly: const {TurnStep.weather},
        ),
        {TurnStep.weather: StepPlace.phone},
      );
      expect(
        policy.specialists(
          _normal(kind: TopicKind.both, looksHard: true),
          phoneOnly: const {TurnStep.disease, TurnStep.weather},
        ),
        {TurnStep.disease: StepPlace.phone, TurnStep.weather: StepPlace.phone},
      );
    });

    test('does not move the other one to the phone', () {
      final x = _normal(kind: TopicKind.both, looksHard: true);
      for (final barred in [TurnStep.disease, TurnStep.weather]) {
        final other = barred == TurnStep.disease
            ? TurnStep.weather
            : TurnStep.disease;
        final places = policy.specialists(x, phoneOnly: {barred});

        expect(places[barred], StepPlace.phone);
        expect(places.keys, unorderedEquals([barred, other]));
      }
    });

    test('is what the choice was when nothing is barred', () {
      final x = _normal(looksHard: true);
      expect(policy.specialists(x), policy.specialists(x, phoneOnly: const {}));
      expect(policy.specialists(x), {TurnStep.weather: StepPlace.cloud});
    });
  });

  group('the settings file is refused when', () {
    void refused(String name, void Function(Map<String, Object?> json) change) {
      test(name, () {
        final json = jsonDecode(_source) as Map<String, Object?>;
        change(json);
        expect(
          () => CostPolicyConfig.parse(jsonEncode(json)),
          throwsFormatException,
        );
      });
    }

    Map<String, Object?> at(Map<String, Object?> json, List<String> path) =>
        path.fold(json, (map, key) => map[key]! as Map<String, Object?>);

    refused('the version is missing', (json) => json.remove('version'));
    refused('a weight is negative', (json) => at(json, ['weights'])['mu'] = -1);
    refused('a rate is above 1', (json) => json['repair_cloud'] = 1.2);
    refused('the hard share is 0', (json) => json['hard_share'] = 0);
    refused('a kind is missing', (json) => at(json, ['kinds']).remove('B'));
    refused(
      'a step has one rate',
      (json) => at(json, ['kinds', 'D', 'q', 'S'])['L'] = [0.5],
    );
    refused('a table has a wrong type', (json) => json['kinds'] = 'none');
  });
}
