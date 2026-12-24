import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

const _shareAll = SharingPolicy(
  allowPhotoUpload: true,
  allowLocation: true,
  allowHistory: true,
);
const _easy = 'What can I spray against target spot on tomato?';
const _hard = 'Should I harvest in Galle tomorrow?';

PlacementSnapshot _snapshot({
  double battery = 0.8,
  ThermalLevel thermal = ThermalLevel.none,
  int memory = 2000000000,
  LinkState link = LinkState.up,
  double rtt = 0,
}) => PlacementSnapshot(
  takenAt: DateTime.utc(2026, 12, 24),
  batteryLevel: battery,
  charging: false,
  thermal: thermal,
  availableMemoryBytes: memory,
  link: link,
  rttMsEwma: rtt,
  failureRateEwma: 0,
);

void main() {
  final source = File('config/turn_router.v1.json').readAsStringSync();
  final config = TurnRouterConfig.parse(source);
  final router = TurnRouter(
    config,
    ExecutionModeResolver(ModeConfig(gatewayConfigured: true)),
  );

  RouteDecision route(
    String text, {
    PlacementSnapshot? snapshot,
    SharingPolicy sharing = _shareAll,
    int imageBytes = 0,
    int placeCount = 0,
    bool sendsLocation = false,
  }) => router.route(
    text,
    placeCount: placeCount,
    snapshot: snapshot ?? _snapshot(),
    planning: PlanningCapability(
      fastPathEligible: false,
      slmInstalled: true,
      slmPeakBytes: 700000000,
    ),
    sharing: sharing,
    imageBytes: imageBytes,
    sendsLocation: sendsLocation,
  );

  group('agrees with the Python copy', () {
    final cases =
        jsonDecode(
              File('test/fixtures/turn_router_cases.json').readAsStringSync(),
            )
            as List<Object?>;
    for (final item in cases.cast<Map<String, Object?>>()) {
      test(item['text']! as String, () {
        final decision = route(
          item['text']! as String,
          imageBytes: item['hasPhoto']! as bool ? 200000 : 0,
          placeCount: item['placeCount']! as int,
        );
        expect([for (final sign in decision.signs) sign.name], item['signs']);
        expect(decision.kind.name, item['kind']);
        expect(
          decision.site,
          item['site'] == 'cloud' ? ExecutionSite.cloud : ExecutionSite.local,
        );
        expect(
          decision.phonePoints,
          closeTo(item['phonePoints']! as num, 0.001),
        );
        expect(
          decision.cloudPoints,
          closeTo(item['cloudPoints']! as num, 0.001),
        );
      });
    }
  });

  test('every kind of question has a cost', () {
    expect(config.costs.keys, {
      for (final kind in QuestionKind.values) kind.name,
      'hard',
    });
  });

  test('a hard question stays on the phone when offline', () {
    final decision = route(_hard, snapshot: _snapshot(link: LinkState.down));
    expect(decision.preferred, ExecutionSite.cloud);
    expect(decision.site, ExecutionSite.local);
    expect(decision.cloudBlockedBy, contains(ReasonCodes.linkDown));
    expect(decision.cloudCanBackUp, isFalse);
  });

  test('an easy question goes to the cloud when the phone cannot run it', () {
    for (final snapshot in [
      _snapshot(battery: 0.05),
      _snapshot(thermal: ThermalLevel.severe),
      _snapshot(memory: 100000000),
    ]) {
      final decision = route(_easy, snapshot: snapshot);
      expect(decision.preferred, ExecutionSite.local);
      expect(decision.site, ExecutionSite.cloud);
      expect(decision.phoneBlockedBy, contains(ReasonCodes.cannotPlan));
    }
  });

  test('nothing leaves the phone without permission', () {
    const none = SharingPolicy();
    final photo = route(_hard, sharing: none, imageBytes: 200000);
    expect(photo.site, ExecutionSite.local);
    expect(photo.cloudBlockedBy, contains(ReasonCodes.sharingForbids));
    final place = route(_hard, sharing: none, sendsLocation: true);
    expect(place.site, ExecutionSite.local);
  });

  test('neither side is chosen when both are blocked', () {
    final decision = route(
      _easy,
      snapshot: _snapshot(battery: 0.05, link: LinkState.down),
    );
    expect(decision.site, isNull);
  });

  test('a slower link adds to the cloud points', () {
    final fast = route(_hard);
    final slow = route(_hard, snapshot: _snapshot(rtt: 1400));
    expect(slow.cloudPoints - fast.cloudPoints, closeTo(1.4 / 15, 1e-9));
  });

  test('an unknown version is refused', () {
    expect(
      () => TurnRouterConfig.parse(
        source.replaceFirst('"version": 1', '"version": 2'),
      ),
      throwsFormatException,
    );
  });
}
