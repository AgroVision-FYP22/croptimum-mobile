import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../../support/mode_samples.dart';

const local = ExecutionSite.local;
const cloud = ExecutionSite.cloud;

RequestProfile build(
  RequestFacts facts, {
  List<(String, ExecutionSite, bool)> implementations = const [],
  PlanningCapability? plan,
  ModeConfig? config,
}) => RequestProfileBuilder(
  registry: registryWith(implementations),
  config: config ?? ModeConfig(),
).build(facts, plan ?? planning());

void main() {
  const identify = ('disease.identify', local, true);
  const lookup = ('disease.lookup', local, true);
  const weather = ('weather.forecast', local, true);

  group('likely operations', () {
    test('an image alone means identification', () {
      final result = build(
        RequestFacts(hasImage: true, imageBytes: 1200, crop: Crop.tomato),
        implementations: [identify],
      );
      expect(result.likelyOps, {'disease.identify'});
      expect(result.hasImage, isTrue);
      expect(result.imageBytes, 1200);
      expect(result.liveDataNeeds, isEmpty);
      expect(result.localCoverage, 1);
      expect(result.contextComplete, isTrue);
    });

    test('weather words mean a forecast and a live-data need', () {
      for (final text in [
        'Will it rain tomorrow?',
        'weather this week',
        'RAINFALL forecast please',
        'what temperature tonight',
      ]) {
        final result = build(RequestFacts(hasImage: false, text: text));
        expect(result.likelyOps, {'weather.forecast'}, reason: text);
        expect(result.liveDataNeeds, {'weather.forecast'}, reason: text);
      }
    });

    test('disease words without an image mean a lookup', () {
      for (final text in [
        'tell me about late blight',
        'brown spots on my plant',
        'what is powdery mildew',
        'the leaves are wilting',
        'is it a virus',
        'leaf curl disease',
      ]) {
        final result = build(RequestFacts(hasImage: false, text: text));
        expect(result.likelyOps, {'disease.lookup'}, reason: text);
        expect(result.liveDataNeeds, isEmpty, reason: text);
      }
    });

    test('disease words with an image do not add a lookup', () {
      final result = build(
        RequestFacts(
          hasImage: true,
          imageBytes: 500,
          text: 'what disease is this',
        ),
      );
      expect(result.likelyOps, {'disease.identify'});
    });

    test('an image and weather words give both operations', () {
      final result = build(
        RequestFacts(hasImage: true, imageBytes: 500, text: 'and the rain?'),
      );
      expect(result.likelyOps, {'disease.identify', 'weather.forecast'});
    });

    test('market words are a live-data need with no operation', () {
      final result = build(
        RequestFacts(hasImage: false, text: 'tomato market price today'),
      );
      expect(result.likelyOps, isEmpty);
      expect(result.liveDataNeeds, {'market.price'});
      expect(result.localCoverage, 1);
    });

    test('words that only contain a keyword do not match', () {
      final result = build(
        RequestFacts(hasImage: false, text: 'training on the terrain'),
      );
      expect(result.likelyOps, isEmpty);
      expect(result.liveDataNeeds, isEmpty);
    });

    test('a request with no recognised words has no likely operation', () {
      final result = build(RequestFacts(hasImage: false, text: 'hello there'));
      expect(result.likelyOps, isEmpty);
      expect(result.localCoverage, 1);
      expect(result.contextComplete, isTrue);
    });

    test('a structured operation overrides the text and the image', () {
      final result = build(
        RequestFacts(
          hasImage: true,
          imageBytes: 500,
          text: 'weather and market price',
          structuredOp: 'disease.lookup',
          crop: Crop.potato,
        ),
        implementations: [lookup],
      );
      expect(result.likelyOps, {'disease.lookup'});
      expect(result.liveDataNeeds, isEmpty);
    });

    test('a structured weather operation is a live-data need', () {
      final result = build(
        RequestFacts(
          hasImage: false,
          structuredOp: 'weather.forecast',
          hasPoint: true,
        ),
      );
      expect(result.liveDataNeeds, {'weather.forecast'});
    });
  });

  group('local coverage', () {
    test(
      'counts the share of likely operations with a ready local implementation',
      () {
        final facts = RequestFacts(
          hasImage: true,
          imageBytes: 500,
          text: 'rain?',
          crop: Crop.tomato,
          hasPoint: true,
        );
        expect(
          build(facts, implementations: [identify, weather]).localCoverage,
          1,
        );
        expect(build(facts, implementations: [identify]).localCoverage, 0.5);
        expect(build(facts).localCoverage, 0);
      },
    );

    test('ignores an implementation that is not ready', () {
      final result = build(
        RequestFacts(hasImage: true, imageBytes: 500, crop: Crop.tomato),
        implementations: [('disease.identify', local, false)],
      );
      expect(result.localCoverage, 0);
    });

    test('ignores an implementation that runs only in the cloud', () {
      final result = build(
        RequestFacts(hasImage: true, imageBytes: 500, crop: Crop.tomato),
        implementations: [('disease.identify', cloud, true)],
      );
      expect(result.localCoverage, 0);
    });

    test(
      'counts an operation covered by a local and a cloud implementation once',
      () {
        final result = build(
          RequestFacts(hasImage: true, imageBytes: 500, crop: Crop.tomato),
          implementations: [identify, ('disease.identify', cloud, true)],
        );
        expect(result.localCoverage, 1);
      },
    );

    test('a ready implementation of another operation does not count', () {
      final result = build(
        RequestFacts(hasImage: true, imageBytes: 500, crop: Crop.tomato),
        implementations: [lookup],
      );
      expect(result.localCoverage, 0);
    });
  });

  group('cached live data', () {
    final facts = RequestFacts(
      hasImage: false,
      text: 'rain tomorrow?',
      hasPoint: true,
    );

    test('needs a ready local implementation of a dated-data operation', () {
      expect(build(facts, implementations: [weather]).cachedDataOps, {
        'weather.forecast',
      });
      expect(build(facts).cachedDataOps, isEmpty);
      expect(
        build(
          facts,
          implementations: [('weather.forecast', local, false)],
        ).cachedDataOps,
        isEmpty,
      );
      expect(
        build(
          facts,
          implementations: [('weather.forecast', cloud, true)],
        ).cachedDataOps,
        isEmpty,
      );
    });

    test('is empty when the operation is not allowed to use dated data', () {
      expect(
        build(
          facts,
          implementations: [weather],
          config: ModeConfig(datedLiveDataOps: {}),
        ).cachedDataOps,
        isEmpty,
      );
    });

    test('never covers market prices by default', () {
      final result = build(
        RequestFacts(hasImage: false, text: 'market price'),
        implementations: [weather],
      );
      expect(result.cachedDataOps, isEmpty);
    });
  });

  group('context', () {
    test('a disease operation needs the crop', () {
      for (final op in ['disease.identify', 'disease.lookup']) {
        expect(
          build(RequestFacts(hasImage: false, structuredOp: op))
              .contextComplete,
          isFalse,
          reason: op,
        );
        expect(
          build(
            RequestFacts(hasImage: false, structuredOp: op, crop: Crop.potato),
          ).contextComplete,
          isTrue,
          reason: op,
        );
      }
    });

    test('a forecast needs a location', () {
      expect(
        build(RequestFacts(hasImage: false, text: 'rain?')).contextComplete,
        isFalse,
      );
      expect(
        build(RequestFacts(hasImage: false, text: 'rain?', hasPoint: true))
            .contextComplete,
        isTrue,
      );
    });

    test('both are needed when both operations are likely', () {
      final facts = RequestFacts(
        hasImage: true,
        imageBytes: 500,
        text: 'rain?',
        crop: Crop.tomato,
      );
      expect(build(facts).contextComplete, isFalse);
    });
  });

  group('location', () {
    RequestFacts facts({String? op, String? text, bool point = true}) =>
        RequestFacts(
          hasImage: false,
          structuredOp: op,
          text: text,
          crop: Crop.tomato,
          hasPoint: point,
        );

    test('counts as shared only when a likely operation uses it', () {
      expect(build(facts(op: 'weather.forecast')).hasPoint, isTrue);
      expect(build(facts(text: 'will it rain')).hasPoint, isTrue);
      expect(build(facts(op: 'disease.lookup')).hasPoint, isFalse);
      expect(build(facts(text: 'what is late blight')).hasPoint, isFalse);
      expect(build(facts(text: 'hello')).hasPoint, isFalse);
    });

    test('is false when no point is known', () {
      expect(
        build(facts(op: 'weather.forecast', point: false)).hasPoint,
        isFalse,
      );
    });

    test('follows the configured location operations', () {
      expect(
        build(
          facts(op: 'disease.lookup'),
          config: ModeConfig(locationOps: {'disease.lookup'}),
        ).hasPoint,
        isTrue,
      );
      expect(
        build(
          facts(op: 'weather.forecast'),
          config: ModeConfig(locationOps: {}),
        ).hasPoint,
        isFalse,
      );
    });

    test('still counts toward context for a forecast', () {
      expect(
        build(
          facts(op: 'weather.forecast'),
          config: ModeConfig(locationOps: {}),
        ).contextComplete,
        isTrue,
      );
    });
  });

  group('copied facts', () {
    test('carries planning and history through', () {
      final result = build(
        RequestFacts(hasImage: false, historyRequested: true),
        plan: planning(fastPathEligible: true),
      );
      expect(result.fastPathEligible, isTrue);
      expect(result.historyRequested, isTrue);
      expect(build(RequestFacts(hasImage: false)).fastPathEligible, isFalse);
    });

    test('does not change the registry', () {
      final registry = registryWith([identify]);
      final before = registry.generation;
      RequestProfileBuilder(
        registry: registry,
        config: ModeConfig(),
      ).build(RequestFacts(hasImage: false, text: 'rain'), planning());
      expect(registry.generation, before);
    });
  });
}
