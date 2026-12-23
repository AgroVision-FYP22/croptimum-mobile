import 'package:croptimum_contracts/croptimum_contracts.dart' show GeoLocation;

import 'input_reading.dart';
import 'message_text.dart';
import 'sri_lanka_places.dart';
import 'sri_lanka_towns.dart';

/// A district or town written in Latin letters in a message.
class NamedPlace {
  const NamedPlace._(
    this.id,
    this.district,
    this.location,
    this.span, {
    required this.isTown,
  });

  final String id;

  /// The `id` of the district it is, or lies in.
  final String district;
  final GeoLocation location;
  final SourceSpan span;
  final bool isTown;
}

/// Every place [message] names in Latin letters, in order. A district named
/// only to say where a town is, as in "Ella, Badulla", is left out, so the
/// nearer position is used.
List<NamedPlace> namedPlacesIn(String message) {
  final all = [
    for (final match in _pattern.allMatches(message))
      if (_places[_key(match[0]!)] case final place?)
        NamedPlace._(
          place.id,
          place.district,
          place.location,
          SourceSpan.of(match),
          isTown: place.isTown,
        ),
  ];
  final towns = {
    for (final place in all)
      if (place.isTown) place.district,
  };
  return [
    for (final place in all)
      if (place.isTown || !towns.contains(place.district)) place,
  ];
}

typedef _Place = ({
  String id,
  String district,
  GeoLocation location,
  bool isTown,
});

/// "Hali-Ela", "Hali Ela" and "Haliela" are one name.
String _key(String name) =>
    name.toLowerCase().replaceAll(RegExp(r'[\s-]+'), '');

final _places = <String, _Place>{
  for (final town in sriLankaTowns)
    for (final name in town.english)
      _key(name): (
        id: town.english.first.replaceAll(RegExp(r'[\s-]+'), '_'),
        district: town.district,
        location: GeoLocation(
          latitude: town.latitude,
          longitude: town.longitude,
        ),
        isTown: true,
      ),
  // A district's own name always means its capital.
  for (final place in sriLankaDistrictPlaces)
    for (final name in place.english)
      _key(name): (
        id: place.id,
        district: place.id,
        location: place.location,
        isTown: false,
      ),
};

final _pattern = () {
  final names = [
    for (final town in sriLankaTowns) ...town.english,
    for (final place in sriLankaDistrictPlaces) ...place.english,
  ]..sort((a, b) => b.length.compareTo(a.length));
  return wholeWords(
    names
        .map(
          (name) =>
              name.split(RegExp(r'[\s-]+')).map(RegExp.escape).join(r'[\s-]*'),
        )
        .join('|'),
  );
}();
