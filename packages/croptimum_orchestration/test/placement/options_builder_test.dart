import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../support/mode_samples.dart' as mode;
import '../support/placement_samples.dart';

void main() {
  final config = loadPlacementConfig();

  PlacementOptionsBuilder builderFor(List<ImplSpec> specs) =>
      PlacementOptionsBuilder(
        registry: placementRegistry(specs),
        config: config,
      );

  group('PlacementOptionsBuilder', () {
    test('lists every candidate in Registry order, local before cloud', () {
      final builder = builderFor([
        impl('disease.identify', ExecutionSite.cloud),
        impl(
          'disease.identify',
          ExecutionSite.local,
          lane: ExecutionLane.vision,
        ),
      ]);
      final options = builder.build(
        graph: graphOf({'t1': 'disease.identify'}),
        mode: ExecutionMode.hybrid,
        carriedData: const {},
      );
      expect(
        [for (final o in options['t1']!) o.implId],
        ['disease.identify-local', 'disease.identify-cloud'],
      );
      expect(options['t1']!.first.lane, ExecutionLane.vision);
      expect(options['t1']!.last.lane, ExecutionLane.cloud);
    });

    test(
      'keeps not-ready options with their availability, so gates can explain',
      () {
        final builder = builderFor([
          impl(
            'disease.identify',
            ExecutionSite.local,
            ready: false,
            reason: 'model_missing',
          ),
        ]);
        final option = builder
            .build(
              graph: graphOf({'t1': 'disease.identify'}),
              mode: ExecutionMode.mobile,
              carriedData: const {},
            )['t1']!
            .single;
        expect(option.availability.ready, isFalse);
        expect(option.availability.reason, 'model_missing');
      },
    );

    test(
      'keeps cloud options in a Mobile turn for the mode gate to reject',
      () {
        final builder = builderFor([
          impl('disease.lookup', ExecutionSite.cloud),
        ]);
        final options = builder.build(
          graph: graphOf({'t1': 'disease.lookup'}),
          mode: ExecutionMode.mobile,
          carriedData: const {},
        );
        expect(options['t1'], hasLength(1));
      },
    );

    test('estimates are unknown until M12', () {
      final options = builderFor([impl('soil.profile', ExecutionSite.local)])
          .build(
            graph: graphOf({'t1': 'soil.profile'}),
            mode: ExecutionMode.hybrid,
            carriedData: const {},
          );
      final estimate = options['t1']!.single.estimate;
      expect(estimate.meanLatencyMs, isNull);
      expect(estimate.p90LatencyMs, isNull);
      expect(estimate.energyMj, isNull);
      expect(estimate.bytes, isNull);
      expect(estimate.quality, isNull);
      expect(estimate.peakMemoryBytes, isNull);
    });

    test('a task with no registered implementation gets an empty list', () {
      final options = builderFor([]).build(
        graph: graphOf({'t1': 'disease.lookup'}),
        mode: ExecutionMode.hybrid,
        carriedData: const {},
      );
      expect(options, {'t1': isEmpty});
    });

    test('lists only the remaining tasks', () {
      final builder = builderFor([
        impl('disease.identify', ExecutionSite.local),
        impl('soil.profile', ExecutionSite.local),
      ]);
      final options = builder.build(
        graph: graphOf(
          {'t1': 'disease.identify', 't2': 'soil.profile'},
          completed: {'t1'},
        ),
        mode: ExecutionMode.hybrid,
        carriedData: const {},
      );
      expect(options.keys, ['t2']);
    });

    group('sensitive data', () {
      final specs = [
        impl('disease.identify', ExecutionSite.local),
        impl('disease.identify', ExecutionSite.cloud),
        impl('weather.forecast', ExecutionSite.cloud),
      ];

      Map<String, List<ImplementationOption>> build(
        Set<SensitiveData> carried,
      ) => builderFor(specs).build(
        graph: graphOf({'t1': 'disease.identify', 't2': 'weather.forecast'}),
        mode: ExecutionMode.hybrid,
        carriedData: carried,
      );

      test('a cloud option exposes what its operation sends and the request carries', () {
        final options = build({SensitiveData.photo, SensitiveData.location});
        expect(options['t1']!.last.sensitiveData, {SensitiveData.photo});
        expect(options['t2']!.single.sensitiveData, {SensitiveData.location});
      });

      test('a local option exposes nothing', () {
        final options = build({SensitiveData.photo, SensitiveData.location});
        expect(options['t1']!.first.exposesSensitiveData, isFalse);
      });

      test('data the request does not carry is not exposed', () {
        final options = build({SensitiveData.location});
        expect(options['t1']!.last.exposesSensitiveData, isFalse);
        expect(options['t2']!.single.sensitiveData, {SensitiveData.location});
      });
    });

    test('refuses a cloud-owned turn', () {
      expect(
        () => builderFor([]).build(
          graph: graphOf({'t1': 'disease.lookup'}),
          mode: ExecutionMode.cloud,
          carriedData: const {},
        ),
        throwsArgumentError,
      );
    });

    test(
      'fails at construction when the config lacks a registered operation',
      () {
        final registry = placementRegistry([
          impl('crop.rotate', ExecutionSite.local),
          impl('disease.lookup', ExecutionSite.local),
          impl('crop.yield', ExecutionSite.cloud),
        ]);
        expect(
          () => PlacementOptionsBuilder(registry: registry, config: config),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('crop.rotate'),
                contains('crop.yield'),
                isNot(contains('disease.lookup')),
              ),
            ),
          ),
        );
      },
    );

    test(
      'an operation in the graph that the registry lacks yields no options',
      () {
        final options =
            builderFor([impl('disease.lookup', ExecutionSite.local)]).build(
              graph: graphOf({'t1': 'soil.profile'}),
              mode: ExecutionMode.hybrid,
              carriedData: const {},
            );
        expect(options, {'t1': isEmpty});
      },
    );

    test('the same inputs give the same options', () {
      final builder = builderFor([
        impl('soil.profile', ExecutionSite.cloud),
        impl('soil.profile', ExecutionSite.local),
      ]);
      List<String> ids() => [
        for (final o in builder.build(
          graph: graphOf({'t1': 'soil.profile'}),
          mode: ExecutionMode.hybrid,
          carriedData: const {},
        )['t1']!)
          o.implId,
      ];
      expect(ids(), ids());
    });
  });

  group('carriedDataOf', () {
    test('maps what the request profile says it carries', () {
      expect(PlacementOptionsBuilder.carriedDataOf(mode.profile()), isEmpty);
      expect(
        PlacementOptionsBuilder.carriedDataOf(
          mode.profile(hasImage: true, hasPoint: true, historyRequested: true),
        ),
        SensitiveData.values.toSet(),
      );
      expect(
        PlacementOptionsBuilder.carriedDataOf(mode.profile(hasImage: true)),
        {SensitiveData.photo},
      );
    });
  });
}
