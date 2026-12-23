import 'dart:math' as math;

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/turn_inputs/sri_lanka_places.dart';
import 'package:croptimum_mobile/app/turn_inputs/sri_lanka_towns.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

/// Each branch of the location rules. Sinhala and Tamil place names are
/// drafts pending native review.
void main() {
  final now = DateTime.utc(2026, 12, 18, 12);
  final kandy = GeoLocation(latitude: 7.2906, longitude: 80.6337);
  final field = GeoLocation(latitude: 7.5, longitude: 80.4);

  PhoneFix fix(GeoLocation at, {Duration age = const Duration(hours: 1)}) =>
      PhoneFix(location: at, takenAt: now.subtract(age));

  TurnLocationResolver resolverWith(_Phone? phone) =>
      TurnLocationResolver(phone: phone, clock: () => now);

  LocationFound found(LocationReading reading) {
    expect(reading, isA<LocationFound>(), reason: '$reading');
    return reading as LocationFound;
  }

  void expectMissing(LocationReading reading, LocationProblem problem) {
    expect(reading, isA<LocationMissing>(), reason: '$reading');
    expect((reading as LocationMissing).problem, problem);
  }

  group('the table of districts', () {
    test('has the 25 districts, each inside the allowed area', () {
      expect(sriLankaDistrictPlaces, hasLength(25));
      expect(sriLankaDistrictPlaces.map((p) => p.id).toSet(), hasLength(25));
      for (final place in sriLankaDistrictPlaces) {
        expect(
          LocationBounds.sriLanka.contains(place.location),
          isTrue,
          reason: place.id,
        );
        expect(place.english, isNotEmpty, reason: place.id);
        expect(place.sinhala, isNotEmpty, reason: place.id);
        expect(place.tamil, isNotEmpty, reason: place.id);
      }
    });

    test('every town has a known district and its own position', () async {
      final districts = {for (final p in sriLankaDistrictPlaces) p.id: p};
      final resolver = resolverWith(null);
      final seen = <String>{};
      for (final town in sriLankaTowns) {
        final district = districts[town.district];
        expect(district, isNotNull, reason: '${town.english}');
        // The widest districts reach about 100 km from their capital.
        final north = (town.latitude - district!.latitude) * 111;
        final east = (town.longitude - district.longitude) * 110;
        expect(
          math.sqrt(north * north + east * east),
          lessThan(100),
          reason: '${town.english}',
        );
        for (final name in town.english) {
          expect(seen.add(name), isTrue, reason: '$name is listed twice');
          final result = found(await resolver.resolve('weather in $name'));
          expect(result.location.latitude, town.latitude, reason: name);
          expect(result.location.longitude, town.longitude, reason: name);
        }
      }
    });

    test('every name finds its own district and no other', () async {
      final resolver = resolverWith(null);
      for (final place in sriLankaDistrictPlaces) {
        for (final name in [
          ...place.english,
          ...place.sinhala,
          ...place.tamil,
        ]) {
          final reading = await resolver.resolve('weather in $name');

          final result = found(reading);
          expect(result.placeName, place.id, reason: name);
          expect(result.location, place.location, reason: name);
          expect(result.source, LocationSource.questionPlace);
          expect(result.isApproximate, isTrue);
        }
      }
    });
  });

  group('a place named in the question', () {
    final cases = <String, String>{
      'Will it rain in Kandy tomorrow': 'kandy',
      'KANDY': 'kandy',
      'rain at nuwara eliya?': 'nuwara_eliya',
      'Nuwaraeliya weather': 'nuwara_eliya',
      'kandy,rain': 'kandy',
      'කොළඹ වැස්සද': 'colombo',
      'කොළඹදී වැස්ස': 'colombo',
      'මහනුවර අද': 'kandy',
      'கொழும்பில் மழையா': 'colombo',
      'கண்டியில் மழை': 'kandy',
      'காலியில் மழை': 'galle',
    };
    cases.forEach((question, id) {
      test('"$question"', () async {
        final result = found(await resolverWith(null).resolve(question));

        expect(result.placeName, id);
      });
    });

    test('a town is used, in any spelling, with its own position', () async {
      for (final (question, id, words) in [
        ('rain in Welimada?', 'welimada', 'Welimada'),
        ('hali ela weather', 'hali_ela', 'hali ela'),
        ('Haliela weather', 'hali_ela', 'Haliela'),
        // The district only says where the town is.
        ('Ella in Badulla district', 'ella', 'Ella'),
        ('Rain in KANDY', 'kandy', 'KANDY'),
      ]) {
        final result = found(await resolverWith(null).resolve(question));
        expect(result.placeName, id, reason: question);
        expect(result.placeWords, words, reason: question);
        expect(result.isApproximate, isTrue);
      }
    });

    test('towns or a town and another district are not guessed', () async {
      for (final question in [
        'Ella or Welimada',
        'Hatton or Kandy',
        'Welimada or කොළඹ',
      ]) {
        expectMissing(
          await resolverWith(null).resolve(question),
          LocationProblem.ambiguousPlace,
        );
      }
    });

    test('Sinhala names match with or without joiners', () async {
      final withJoiner = 'ත්${String.fromCharCode(0x200d)}රිකුණාමලය';
      for (final name in [withJoiner, 'ත්රිකුණාමලය']) {
        final result = found(await resolverWith(null).resolve('$name අද'));
        expect(result.placeName, 'trincomalee', reason: name);
      }
    });

    test('a longer word is not a place', () async {
      for (final question in [
        'Mataram rain',
        'kandyan paddy',
        'galleon',
        'காலிபிளவர் நோய்',
        'will it rain',
        '',
      ]) {
        expectMissing(
          await resolverWith(null).resolve(question),
          LocationProblem.noneAvailable,
        );
      }
    });

    test('two different districts are not guessed between', () async {
      expectMissing(
        await resolverWith(null).resolve('Kandy or Colombo'),
        LocationProblem.ambiguousPlace,
      );
    });

    test('the same district twice is one district', () async {
      expect(
        found(await resolverWith(null).resolve('Kandy, kandy, මහනුවර'))
            .placeName,
        'kandy',
      );
    });

    test('an ambiguous question is not rescued by the saved field', () async {
      final phone = _Phone(fix(kandy));

      final reading = await resolverWith(phone)
          .resolve('Galle or Matara', profile: FieldProfile(location: field));

      expectMissing(reading, LocationProblem.ambiguousPlace);
      expect(phone.calls, 0);
    });

    test('beats the saved field and the phone, which is not asked', () async {
      final phone = _Phone(fix(kandy));

      final result = found(
        await resolverWith(phone)
            .resolve('rain in Galle', profile: FieldProfile(location: field)),
      );

      expect(result.source, LocationSource.questionPlace);
      expect(result.placeName, 'galle');
      expect(phone.calls, 0);
    });
  });

  group('the saved field', () {
    test('is used when no place is named, without asking the phone', () async {
      final phone = _Phone(fix(kandy));

      final result = found(
        await resolverWith(phone)
            .resolve('will it rain', profile: FieldProfile(location: field)),
      );

      expect(result.source, LocationSource.savedField);
      expect(result.location, field);
      expect(result.isApproximate, isFalse);
      expect(phone.calls, 0);
    });

    test('outside the allowed area falls through to the phone', () async {
      final far = GeoLocation(latitude: 37.4, longitude: -122.1);
      final phone = _Phone(fix(kandy));

      final result = found(
        await resolverWith(phone)
            .resolve('rain', profile: FieldProfile(location: far)),
      );

      expect(result.source, LocationSource.phoneGps);
      expect(phone.calls, 1);
    });

    test(
      'outside the area and no phone position is reported as such',
      () async {
        final far = GeoLocation(latitude: 37.4, longitude: -122.1);

        expectMissing(
          await resolverWith(_Phone(null))
              .resolve('rain', profile: FieldProfile(location: far)),
          LocationProblem.outsideArea,
        );
      },
    );

    test('a profile with only a crop is not a position', () async {
      expectMissing(
        await resolverWith(_Phone(null))
            .resolve('rain', profile: const FieldProfile(crop: 'paddy')),
        LocationProblem.noneAvailable,
      );
    });
  });

  group('the phone', () {
    test('supplies the last known position', () async {
      final phone = _Phone(fix(kandy));

      final result = found(await resolverWith(phone).resolve('rain today'));

      expect(result.source, LocationSource.phoneGps);
      expect(result.location, kandy);
      expect(result.isApproximate, isFalse);
      expect(phone.calls, 1);
    });

    test('no position (refused, off or none stored) means ask', () async {
      expectMissing(
        await resolverWith(_Phone(null)).resolve('rain'),
        LocationProblem.noneAvailable,
      );
    });

    test('no phone source means ask', () async {
      expectMissing(
        await resolverWith(null).resolve('rain'),
        LocationProblem.noneAvailable,
      );
    });

    test('a position outside the area is refused', () async {
      final emulator = GeoLocation(latitude: 37.422, longitude: -122.084);

      expectMissing(
        await resolverWith(_Phone(fix(emulator))).resolve('rain'),
        LocationProblem.outsideArea,
      );
    });

    test('a stale position is not used', () async {
      final old = fix(kandy, age: const Duration(hours: 25));

      expectMissing(
        await resolverWith(_Phone(old)).resolve('rain'),
        LocationProblem.noneAvailable,
      );
    });

    test('a position just inside the age limit is used', () async {
      final recent = fix(kandy, age: const Duration(hours: 24));

      expect(
        found(await resolverWith(_Phone(recent)).resolve('rain')).source,
        LocationSource.phoneGps,
      );
    });

    test('the age limit can be set', () async {
      final strict = TurnLocationResolver(
        phone: _Phone(fix(kandy, age: const Duration(hours: 2))),
        maxPhoneFixAge: const Duration(hours: 1),
        clock: () => now,
      );

      expectMissing(
        await strict.resolve('rain'),
        LocationProblem.noneAvailable,
      );
    });
  });

  group('the allowed area', () {
    test('has fixed edges', () {
      const area = LocationBounds.sriLanka;

      bool at(double lat, double lon) =>
          area.contains(GeoLocation(latitude: lat, longitude: lon));

      expect(at(5.7, 79.5), isTrue);
      expect(at(10.0, 82.0), isTrue);
      expect(at(5.69, 80), isFalse);
      expect(at(10.01, 80), isFalse);
      expect(at(7, 79.49), isFalse);
      expect(at(7, 82.01), isFalse);
    });

    test('can be widened for other countries', () async {
      final world = TurnLocationResolver(
        phone: _Phone(fix(GeoLocation(latitude: 51.5, longitude: -0.1))),
        bounds: const LocationBounds(
          minLatitude: -90,
          maxLatitude: 90,
          minLongitude: -180,
          maxLongitude: 180,
        ),
        clock: () => now,
      );

      expect(
        found(await world.resolve('rain')).source,
        LocationSource.phoneGps,
      );
    });
  });
}

class _Phone implements PhoneLocationSource {
  _Phone(this.fix);

  final PhoneFix? fix;
  int calls = 0;

  @override
  Future<PhoneFix?> lastKnown() async {
    calls++;
    return fix;
  }
}
