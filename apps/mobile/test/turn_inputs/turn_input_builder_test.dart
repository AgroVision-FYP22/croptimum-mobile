import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/turn_inputs/input_reading.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_soil_knowledge.dart';

void main() {
  final now = DateTime.utc(2026, 12, 18, 12);
  final kandy = GeoLocation(latitude: 7.2906, longitude: 80.6337);
  final field = GeoLocation(latitude: 7.5, longitude: 80.4);

  TurnInputBuilder builder({
    PhoneFix? phone,
    FieldProfile? profile,
    bool noPhone = false,
    SoilKnowledge? soil,
  }) => TurnInputBuilder(
    dates: TurnDateReader(clock: () => now),
    locations: TurnLocationResolver(
      phone: noPhone ? null : _Phone(phone),
      clock: () => now,
    ),
    profiles: profile == null ? null : InMemoryFieldProfileSource(profile),
    soil: soil,
  );

  PhoneFix fix(GeoLocation at) =>
      PhoneFix(location: at, takenAt: now.subtract(const Duration(hours: 1)));

  Map<String, bool> presence(TurnInputs inputs) => {
    for (final slot in inputs.planningInputs) slot.name: slot.present,
  };

  group('a farmer who names a district', () {
    late TurnInputs inputs;

    setUp(() async {
      inputs = await builder().build(
        question: 'Will it rain in Kandy tomorrow',
      );
    });

    test('has every slot the weather agent needs', () {
      expect(inputs.has(turnSlotLocation), isTrue);
      expect(inputs.has(turnSlotDate), isTrue);
      expect(inputs.values[turnSlotLocation]!.type, locationValueType);
      expect(inputs.values[turnSlotLocation]!.value, kandy);
      expect(inputs.values[turnSlotDate]!.type, dateValueType);
      expect(inputs.values[turnSlotDate]!.value, '2026-12-19');
      expect(inputs.dateProblem, isNull);
      expect(inputs.locationProblem, isNull);
    });

    test('records that the place is only a district', () {
      expect(inputs.notes, {noteApproximateLocation});
      expect(inputs.versions.containsKey('note:approximate_location'), isTrue);
      expect(inputs.location!.isApproximate, isTrue);
    });

    test('shows the Planner every slot and which are filled', () {
      expect(presence(inputs), {
        'question': true,
        'location': true,
        'date': true,
        'crop': false,
        'photo': false,
        'area': false,
        'fertilizer_conditions': true,
        'soil_test': false,
        'pest_name': false,
      });
      expect(inputs.planningInputs.map((s) => s.type), [
        questionValueType,
        locationValueType,
        dateValueType,
        cropValueType,
        photoValueType,
        areaValueType,
        fertilizerConditionsValueType,
        soilTestValueType,
        pestNameValueType,
      ]);
    });

    test('gives each filled slot a version, and notes their own', () {
      expect(inputs.versions.keys.toSet(), {
        'question',
        'location',
        'date',
        'fertilizer_conditions',
        'note:approximate_location',
      });
      for (final entry in inputs.versions.entries) {
        expect(entry.value.key, entry.key);
        expect(entry.value.version, 1);
        expect(entry.value.digest, hasLength(64));
      }
    });
  });

  group('location', () {
    test('comes from the saved field before the phone', () async {
      final inputs = await builder(
        phone: fix(kandy),
        profile: FieldProfile(location: field),
      ).build(question: 'will it rain');

      expect(inputs.values[turnSlotLocation]!.value, field);
      expect(inputs.location!.source, LocationSource.savedField);
      expect(inputs.notes, isEmpty);
    });

    test('comes from the phone when nothing else is known', () async {
      final inputs = await builder(phone: fix(kandy)).build(question: 'rain?');

      expect(inputs.values[turnSlotLocation]!.value, kandy);
      expect(inputs.location!.source, LocationSource.phoneGps);
    });

    test('when denied, the slot is empty and the Planner will ask', () async {
      final inputs = await builder().build(question: 'will it rain tomorrow');

      expect(inputs.has(turnSlotLocation), isFalse);
      expect(inputs.locationProblem, LocationProblem.noneAvailable);
      expect(presence(inputs)['location'], isFalse);
      expect(presence(inputs)['date'], isTrue);
    });

    test('without a phone source it is also empty', () async {
      final inputs = await builder(noPhone: true).build(question: 'rain');

      expect(inputs.has(turnSlotLocation), isFalse);
    });

    test('a position outside the area is not used', () async {
      final far = GeoLocation(latitude: 37.4, longitude: -122.1);

      final inputs = await builder(phone: fix(far)).build(question: 'rain');

      expect(inputs.has(turnSlotLocation), isFalse);
      expect(inputs.locationProblem, LocationProblem.outsideArea);
    });

    test('two districts leave the slot empty', () async {
      final inputs = await builder(phone: fix(kandy))
          .build(question: 'Kandy or Galle');

      expect(inputs.has(turnSlotLocation), isFalse);
      expect(inputs.locationProblem, LocationProblem.ambiguousPlace);
    });
  });

  group('date', () {
    test('no date words means today, with no note', () async {
      final inputs = await builder(phone: fix(kandy)).build(question: 'rain?');

      expect(inputs.values[turnSlotDate]!.value, '2026-12-18');
      expect(inputs.date!.source, DateSource.today);
      expect(inputs.notes, isEmpty);
    });

    test('a span gives one day and a note that says so', () async {
      final inputs = await builder(phone: fix(kandy))
          .build(question: 'rain this week?');

      expect(inputs.values[turnSlotDate]!.value, '2026-12-18');
      expect(inputs.notes, {noteOneDayCovered});
    });

    test('the picker wins', () async {
      final inputs = await builder(phone: fix(kandy))
          .build(question: 'rain tomorrow', pickedDate: '2026-12-22');

      expect(inputs.values[turnSlotDate]!.value, '2026-12-22');
    });

    for (final entry in {
      'rain yesterday': DateProblem.past,
      'rain on 2027-03-01': DateProblem.tooFarAhead,
      'rain next week': DateProblem.ambiguous,
      'today or tomorrow': DateProblem.ambiguous,
    }.entries) {
      test('"${entry.key}" leaves the slot empty with a reason', () async {
        final inputs = await builder(phone: fix(kandy))
            .build(question: entry.key);

        expect(inputs.has(turnSlotDate), isFalse);
        expect(inputs.dateProblem, entry.value);
        expect(presence(inputs)['date'], isFalse);
        expect(presence(inputs)['location'], isTrue);
      });
    }
  });

  group('crop, photo and question', () {
    test('the crop comes from the saved field', () async {
      final inputs = await builder(
        phone: fix(kandy),
        profile: const FieldProfile(crop: ' paddy '),
      ).build(question: 'rain');

      expect(inputs.values[turnSlotCrop]!.value, 'paddy');
      expect(inputs.values[turnSlotCrop]!.type, cropValueType);
    });

    test('with no saved field the crop is absent', () async {
      final inputs = await builder(phone: fix(kandy)).build(question: 'rain');

      expect(inputs.has(turnSlotCrop), isFalse);
    });

    test('a photo is carried as its stored reference', () async {
      final inputs = await builder(phone: fix(kandy)).build(
        question: 'what is this bug',
        photoReference: 'content://photos/42',
      );

      expect(inputs.values[turnSlotPhoto]!.type, photoValueType);
      expect(inputs.values[turnSlotPhoto]!.value, 'content://photos/42');
      expect(presence(inputs)['photo'], isTrue);
    });

    test('a blank photo reference is no photo', () async {
      final inputs = await builder(phone: fix(kandy))
          .build(question: 'rain', photoReference: '  ');

      expect(inputs.has(turnSlotPhoto), isFalse);
    });

    test('the question is trimmed, and an empty one is absent', () async {
      final spaced = await builder(phone: fix(kandy))
          .build(question: '  rain  ');
      final empty = await builder(phone: fix(kandy)).build(question: '   ');

      expect(spaced.values[turnSlotQuestion]!.value, 'rain');
      expect(spaced.values[turnSlotQuestion]!.type, questionValueType);
      expect(empty.has(turnSlotQuestion), isFalse);
    });
  });

  group('facts read from the message', () {
    test('fill their slots, with the types the soil agent declares', () async {
      final inputs = await builder(soil: CropNamesOnly()).build(
        question: 'pH 5.2, 2 acres of irrigated paddy, how much fertilizer?',
      );

      expect(inputs.values[turnSlotCrop]!.value, 'paddy');
      expect(
        inputs.values[turnSlotArea]!.value,
        FieldArea(amountTenths: 20, unit: AreaUnit.acre),
      );
      expect(
        inputs.values[turnSlotConditions]!.value,
        FertilizerConditions(water: WaterRegime.irrigated),
      );
      expect(
        inputs.values[turnSlotSoilTest]!.value,
        SoilTestValues(phTenths: 52),
      );
      for (final slot in inputs.values.keys) {
        expect(inputs.values[slot]!.type, TurnInputs.slotTypes[slot]);
        expect(inputs.versions, contains(slot));
      }
      expect(inputs.readings[turnSlotArea]!.spans.single.text, '2 acres');
    });

    test('a crop in the message wins over the saved one', () async {
      final both = builder(
        soil: CropNamesOnly(),
        profile: const FieldProfile(crop: 'paddy'),
      );

      final named = await both.build(question: 'urea for okra');
      final silent = await both.build(question: 'how much urea');

      expect(named.values[turnSlotCrop]!.value, 'okra');
      expect(silent.values[turnSlotCrop]!.value, 'paddy');
    });

    test('an unclear crop is not replaced by the saved one', () async {
      final inputs = await builder(
        soil: CropNamesOnly(),
        profile: const FieldProfile(crop: 'paddy'),
      ).build(question: 'urea for okra and chilli');

      expect(inputs.has(turnSlotCrop), isFalse);
      expect(inputs.readings[turnSlotCrop]!.notes, {ReaderNote.severalCrops});
      expect(inputs.notes, isEmpty, reason: 'not stated in every answer');
    });

    test('crop names are read once, and again after a failure', () async {
      final soil = CropNamesOnly(fail: true);
      final inputs = builder(soil: soil, phone: fix(kandy));

      final failed = await inputs.build(question: 'rain on my okra');
      soil.fail = false;
      final read = await inputs.build(question: 'okra');
      await inputs.build(question: 'okra');

      expect(failed.has(turnSlotCrop), isFalse);
      expect(failed.has(turnSlotLocation), isTrue);
      expect(failed.readings[turnSlotCrop]!.notes, {
        ReaderNote.cropNamesUnavailable,
      });
      expect(read.values[turnSlotCrop]!.value, 'okra');
      expect(soil.calls, 2);
    });

    test('a different value has a different digest', () async {
      Future<String> digest(String question, String slot) async =>
          (await builder().build(question: question)).versions[slot]!.digest;

      expect(
        await digest('2 acres', turnSlotArea),
        isNot(await digest('3 acres', turnSlotArea)),
      );
      expect(
        await digest('pH 5.2', turnSlotSoilTest),
        isNot(await digest('pH 5.3', turnSlotSoilTest)),
      );
      expect(
        await digest('dry zone', turnSlotConditions),
        isNot(await digest('wet zone', turnSlotConditions)),
      );
    });
  });

  group('versions', () {
    test(
      'are the same for the same inputs and differ when a value does',
      () async {
        Future<Map<String, String>> digests(String question) async {
          final inputs = await builder(phone: fix(kandy))
              .build(question: question);
          return {
            for (final e in inputs.versions.entries) e.key: e.value.digest,
          };
        }

        final a = await digests('rain tomorrow');
        final b = await digests('rain tomorrow');
        final c = await digests('rain on 20 Dec');

        expect(a, b);
        expect(c['date'], isNot(a['date']));
        expect(c['location'], a['location']);
      },
    );

    test('are valid to start a turn with', () async {
      final inputs = await builder().build(question: 'rain in Galle today');

      // The start request refuses task-output keys and mismatched keys.
      expect(
        () => StartTurnRequest(
          plan: _emptyPlan,
          deadline: now.add(const Duration(minutes: 1)),
          locale: 'en-LK',
          initialSnapshotSequence: 0,
          initialInputVersions: inputs.versions,
        ),
        returnsNormally,
      );
    });
  });

  test('the Planner sees the words each value was read from', () async {
    Future<Map<String, String?>> words(String question) async {
      final inputs = await builder(soil: CropNamesOnly())
          .build(question: question);
      return {
        for (final slot in inputs.planningInputs)
          if (slot.present) slot.name: slot.sourceText,
      };
    }

    final read = await words(
      'My soil is pH 5.4. How much urea for 2 acres of rainfed Maize in Kandy?',
    );
    expect(read[turnSlotLocation], 'Kandy');
    expect(read[turnSlotCrop], 'Maize');
    expect(read[turnSlotArea], '2 acres');
    expect(read[turnSlotConditions], 'rainfed');
    expect(read[turnSlotSoilTest], '5.4');
    expect(read[turnSlotQuestion], isNull);

    // A district is part of the conditions, but only the location shows it.
    final district = await words('How much urea for maize in Kandy?');
    expect(district, containsPair(turnSlotConditions, null));
    expect(district[turnSlotLocation], 'Kandy');
    final both = await words('In Kandy, how much urea for rainfed maize?');
    expect(both[turnSlotConditions], 'rainfed');

    // Refused values are not shown at all.
    expect(await words('urea for maize and tomato'), isNot(contains('crop')));
  });
}

final _emptyPlan = ValidatedPlan(
  turn: ResolvedTurn(
    turnId: 'turn-1',
    revision: 1,
    mode: ExecutionMode.mobile,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local},
    permissions: const ExecutionPermissions(),
    policyVersion: 'policy-1',
  ),
  catalogVersion: 1,
  tasks: const [],
);

class _Phone implements PhoneLocationSource {
  _Phone(this.fix);

  final PhoneFix? fix;

  @override
  Future<PhoneFix?> lastKnown() async => fix;
}
