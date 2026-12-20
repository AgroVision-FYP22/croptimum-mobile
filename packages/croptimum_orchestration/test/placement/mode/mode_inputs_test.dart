import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

void main() {
  group('RequestFacts', () {
    test('has no image bytes without an image and some with one', () {
      expect(RequestFacts(hasImage: false).imageBytes, 0);
      expect(() => RequestFacts(hasImage: true), throwsArgumentError);
      expect(
        () => RequestFacts(hasImage: false, imageBytes: 10),
        throwsArgumentError,
      );
      expect(
        () => RequestFacts(hasImage: true, imageBytes: -1),
        throwsArgumentError,
      );
    });

    test('rejects empty text and a badly formed operation', () {
      expect(
        () => RequestFacts(hasImage: false, text: ''),
        throwsArgumentError,
      );
      for (final op in ['', 'disease', 'Disease.lookup', 'disease.']) {
        expect(
          () => RequestFacts(hasImage: false, structuredOp: op),
          throwsArgumentError,
          reason: op,
        );
      }
      expect(
        RequestFacts(
          hasImage: false,
          structuredOp: 'disease.lookup',
          crop: Crop.potato,
        ).structuredOp,
        'disease.lookup',
      );
    });
  });

  group('PlanningCapability', () {
    test('rejects a non-positive model size and negative energy', () {
      expect(
        () => PlanningCapability(
          fastPathEligible: false,
          slmInstalled: true,
          slmPeakBytes: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => PlanningCapability(
          fastPathEligible: false,
          slmInstalled: true,
          planningEnergyMj: -1,
        ),
        throwsArgumentError,
      );
      expect(
        PlanningCapability(
          fastPathEligible: true,
          slmInstalled: false,
        ).slmPeakBytes,
        isNull,
      );
    });
  });

  group('ModeConfig', () {
    test('defaults follow methodology B6, with no gateway in phase 1', () {
      final config = ModeConfig();
      expect(config.batteryCritical, 0.10);
      expect(config.thermalGate, ThermalLevel.severe);
      expect(config.memoryMargin, 0.20);
      expect(config.rttLimitMs, 1500);
      expect(config.failureLimit, 0.30);
      expect(config.coverageMin, 0.8);
      expect(config.gatewayConfigured, isFalse);
      expect(config.datedLiveDataOps, {'weather.forecast'});
      expect(config.locationOps, {'weather.forecast'});
    });

    test('rejects out-of-range limits', () {
      expect(() => ModeConfig(batteryCritical: 1.1), throwsArgumentError);
      expect(() => ModeConfig(failureLimit: -0.1), throwsArgumentError);
      expect(() => ModeConfig(coverageMin: double.nan), throwsArgumentError);
      expect(() => ModeConfig(memoryMargin: -0.1), throwsArgumentError);
      expect(
        () => ModeConfig(rttLimitMs: double.infinity),
        throwsArgumentError,
      );
    });

    test('the dated-data set cannot be changed afterwards', () {
      final ops = {'weather.forecast'};
      final config = ModeConfig(datedLiveDataOps: ops);
      ops.add('market.price');
      expect(config.datedLiveDataOps, {'weather.forecast'});
      expect(() => config.datedLiveDataOps.add('x'), throwsUnsupportedError);
    });

    test('the location set cannot be changed afterwards', () {
      final ops = {'weather.forecast'};
      final config = ModeConfig(locationOps: ops);
      ops.add('disease.lookup');
      expect(config.locationOps, {'weather.forecast'});
      expect(() => config.locationOps.add('x'), throwsUnsupportedError);
    });
  });

  group('RequestProfile', () {
    RequestProfile build({
      bool hasImage = false,
      int imageBytes = 0,
      double coverage = 1,
      Set<String> live = const {},
      Set<String> cached = const {},
    }) => RequestProfile(
      hasImage: hasImage,
      imageBytes: imageBytes,
      likelyOps: const {},
      liveDataNeeds: live,
      cachedDataOps: cached,
      contextComplete: true,
      localCoverage: coverage,
      fastPathEligible: false,
      historyRequested: false,
      hasPoint: false,
    );

    test('rejects an image size that disagrees with hasImage', () {
      expect(() => build(hasImage: true), throwsArgumentError);
      expect(() => build(imageBytes: 5), throwsArgumentError);
    });

    test('rejects coverage outside 0 to 1', () {
      expect(() => build(coverage: 1.1), throwsArgumentError);
      expect(() => build(coverage: -0.1), throwsArgumentError);
      expect(() => build(coverage: double.nan), throwsArgumentError);
    });

    test('rejects cached data for a need it does not have', () {
      expect(() => build(cached: {'weather.forecast'}), throwsArgumentError);
      expect(
        build(
          live: {'weather.forecast'},
          cached: {'weather.forecast'},
        ).cachedDataOps,
        {'weather.forecast'},
      );
    });
  });

  group('reason codes', () {
    test('every code can go into a ModeDecision', () {
      final codes = [
        ReasonCodes.prefFeasible,
        ReasonCodes.prefInfeasible,
        ReasonCodes.autoHybrid,
        ReasonCodes.autoCloud,
        ReasonCodes.autoMobile,
        ReasonCodes.fallbackUsed,
        ReasonCodes.hybridCannotPlanCloud,
        ReasonCodes.noMode,
        ReasonCodes.linkDown,
        ReasonCodes.linkSlow,
        ReasonCodes.linkUnreliable,
        ReasonCodes.gatewayNotConfigured,
        ReasonCodes.sharingForbids,
        ReasonCodes.cannotPlan,
        ReasonCodes.cannotPlanSlmMissing,
        ReasonCodes.cannotPlanSlmSizeUnknown,
        ReasonCodes.cannotPlanMemory,
        ReasonCodes.cannotPlanThermal,
        ReasonCodes.cannotPlanBattery,
        ReasonCodes.lowCoverage,
        ReasonCodes.liveDataUnavailable,
        ReasonCodes.planningTooCostly,
        for (final field in [
          'battery',
          'charging',
          'thermal',
          'memory',
          'link',
          'rtt',
          'failure_rate',
        ])
          ReasonCodes.snapshotUnknown(field),
      ];
      expect(codes.toSet().length, codes.length);
      final decision = ModeDecision(
        needsConsent: false,
        reasonCodes: codes,
        capabilityWarnings: [ModeWarnings.cachedData('weather.forecast')],
      );
      expect(decision.capabilityWarnings, ['cached_data.weather.forecast']);
    });
  });
}
