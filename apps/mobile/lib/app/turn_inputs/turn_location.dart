import 'package:croptimum_contracts/croptimum_contracts.dart' show GeoLocation;

import 'named_places.dart';
import 'sri_lanka_places.dart';

/// The area a forecast may be asked for. A point outside it is not used, so
/// a phone abroad or an emulator's default position never reaches the
/// forecast. The weather worker itself accepts any place on Earth.
class LocationBounds {
  const LocationBounds({
    required this.minLatitude,
    required this.maxLatitude,
    required this.minLongitude,
    required this.maxLongitude,
  });

  /// Sri Lanka with its surrounding waters.
  static const sriLanka = LocationBounds(
    minLatitude: 5.7,
    maxLatitude: 10.0,
    minLongitude: 79.5,
    maxLongitude: 82.0,
  );

  final double minLatitude;
  final double maxLatitude;
  final double minLongitude;
  final double maxLongitude;

  bool contains(GeoLocation point) =>
      point.latitude >= minLatitude &&
      point.latitude <= maxLatitude &&
      point.longitude >= minLongitude &&
      point.longitude <= maxLongitude;
}

enum LocationSource { questionPlace, savedField, phoneGps }

/// Why no position was found. The farmer is asked where.
enum LocationProblem {
  /// The question names more than one district.
  ambiguousPlace,

  /// A position was available but outside the allowed area.
  outsideArea,

  /// Nothing was named, saved or available from the phone.
  noneAvailable,
}

sealed class LocationReading {
  const LocationReading();
}

final class LocationFound extends LocationReading {
  const LocationFound(
    this.location,
    this.source, {
    this.placeName,
    this.placeWords,
  });

  final GeoLocation location;
  final LocationSource source;

  /// The district or town named in the question, when [source] is
  /// `questionPlace`.
  final String? placeName;

  /// That place as the farmer wrote it, when it is in Latin letters.
  final String? placeWords;

  /// The position stands for a whole district or town, not for the field.
  bool get isApproximate => source == LocationSource.questionPlace;
}

final class LocationMissing extends LocationReading {
  const LocationMissing(this.problem);

  final LocationProblem problem;
}

/// A field the farmer has saved. Only what the workflow needs.
class FieldProfile {
  const FieldProfile({this.location, this.crop});

  final GeoLocation? location;
  final String? crop;
}

abstract interface class FieldProfileSource {
  Future<FieldProfile?> current();
}

/// Holds one profile in memory until saved fields have storage.
class InMemoryFieldProfileSource implements FieldProfileSource {
  InMemoryFieldProfileSource([this.profile]);

  FieldProfile? profile;

  @override
  Future<FieldProfile?> current() async => profile;
}

/// A position read from the phone.
class PhoneFix {
  const PhoneFix({required this.location, required this.takenAt});

  final GeoLocation location;
  final DateTime takenAt;
}

/// The phone's last known position. It returns null when the farmer has
/// refused permission, location is switched off, or there is no fix. It never
/// asks the phone to start a new, battery-hungry reading.
abstract interface class PhoneLocationSource {
  Future<PhoneFix?> lastKnown();
}

/// Finds the place a question is about, trying in this order:
///
///  1. a district or town named in the question;
///  2. the saved field's position;
///  3. the phone's last known position;
///  4. nothing, so the farmer is asked.
///
/// The phone is not asked at all when an earlier step succeeds.
class TurnLocationResolver {
  TurnLocationResolver({
    this.phone,
    this.bounds = LocationBounds.sriLanka,
    this.maxPhoneFixAge = const Duration(hours: 24),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final PhoneLocationSource? phone;
  final LocationBounds bounds;

  /// An older phone position is not used: the farmer may have moved.
  final Duration maxPhoneFixAge;
  final DateTime Function() _clock;

  Future<LocationReading> resolve(
    String question, {
    FieldProfile? profile,
  }) async {
    final named = _namedPlaces(question);
    if (named.length > 1) {
      return const LocationMissing(LocationProblem.ambiguousPlace);
    }
    if (named.length == 1) return named.values.single;

    var rejected = false;
    final saved = profile?.location;
    if (saved != null) {
      if (bounds.contains(saved)) {
        return LocationFound(saved, LocationSource.savedField);
      }
      rejected = true;
    }

    final fix = await phone?.lastKnown();
    if (fix != null &&
        _clock().toUtc().difference(fix.takenAt.toUtc()) <= maxPhoneFixAge) {
      if (bounds.contains(fix.location)) {
        return LocationFound(fix.location, LocationSource.phoneGps);
      }
      rejected = true;
    }

    return LocationMissing(
      rejected ? LocationProblem.outsideArea : LocationProblem.noneAvailable,
    );
  }

  /// The distinct places the question names, by district and position.
  Map<String, LocationFound> _namedPlaces(String question) {
    final found = <String, LocationFound>{};
    for (final place in namedPlacesIn(question)) {
      found.putIfAbsent(
        place.id,
        () => LocationFound(
          place.location,
          LocationSource.questionPlace,
          placeName: place.id,
          placeWords: place.span.text,
        ),
      );
    }
    final text = _clean(question);
    for (final place in sriLankaDistrictPlaces) {
      if (found.containsKey(place.id) || !_mentions(text, place)) continue;
      found[place.id] = LocationFound(
        place.location,
        LocationSource.questionPlace,
        placeName: place.id,
      );
    }
    return found;
  }

  bool _mentions(String text, DistrictPlace place) =>
      place.sinhala.any((name) => _matchesInflected(text, _clean(name))) ||
      place.tamil.any(
        (name) => _matchesInflected(text, _tamilStem(_clean(name))),
      );

  static String _clean(String name) =>
      name.replaceAll(RegExp('[\u200b\u200c\u200d\ufeff]'), '');

  /// Sinhala and Tamil names take endings ("-ට", "-இல்"), so a longer word
  /// that starts with the name matches. A name of only two letters would match
  /// too many words, so it must stand alone.
  bool _matchesInflected(String text, String stem) {
    final letters = stem.replaceAll(RegExp(r'\p{M}', unicode: true), '');
    final pattern = letters.runes.length <= 2
        ? _wholeWord(stem)
        : _wordStart(stem);
    return pattern.hasMatch(text);
  }

  /// A Tamil ending changes the last sound: கொழும்பு becomes கொழும்பில். The
  /// stem drops a final "u" sign, or a final consonant with its dot.
  static String _tamilStem(String name) {
    final runes = name.runes.toList();
    if (runes.isEmpty) return name;
    if (runes.last == 0x0BC1) runes.removeLast();
    if (runes.length > 2 && runes.last == 0x0BCD) {
      runes
        ..removeLast()
        ..removeLast();
    }
    return String.fromCharCodes(runes);
  }

  static RegExp _wholeWord(String name) => RegExp(
    '(?<![\\p{L}\\p{M}\\p{N}])${RegExp.escape(name)}(?![\\p{L}\\p{M}\\p{N}])',
    unicode: true,
  );

  static RegExp _wordStart(String name) =>
      RegExp('(?<![\\p{L}\\p{M}\\p{N}])${RegExp.escape(name)}', unicode: true);
}
