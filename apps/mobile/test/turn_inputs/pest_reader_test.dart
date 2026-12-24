import 'dart:convert';
import 'dart:io';

import 'package:croptimum_mobile/app/turn_inputs/input_reading.dart';
import 'package:croptimum_mobile/app/turn_inputs/pest_names.dart';
import 'package:croptimum_mobile/app/turn_inputs/pest_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// As the Android lookup compares names, in `PestAssets.java`.
  String normalise(String name) => name
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  final catalog = [
    for (final entry in jsonDecode(
      File('../../knowledge_packs/pest/catalog.json').readAsStringSync(),
    ) as List)
      {
        normalise((entry as Map)['label'] as String),
        normalise(entry['scientificName'] as String),
      },
  ];
  int listed(String name) =>
      catalog.where((names) => names.contains(normalise(name))).length;

  test('the pack finds every name the reader gives as its own', () {
    for (final name in packPestNames.keys) {
      expect(listed(name), 1, reason: name);
    }
  });

  test('the pack has none of the pests listed as outside it', () {
    for (final names in otherPestNames) {
      expect(listed(names.first), 0, reason: names.first);
    }
  });

  test('no name stands for two pests', () {
    final all = [
      for (final names in packPestNames.values) ...names,
      for (final names in otherPestNames) ...names,
    ];
    expect(all.toSet(), hasLength(all.length));
  });

  final found = <String, String>{
    'thrips on onions': 'Thrips',
    'How do I get rid of THRIPS?': 'Thrips',
    'my beans have aphids': 'aphids',
    'an aphid on the leaf': 'aphids',
    'chilli thrips on my plants': 'Scirtothrips dorsalis Hood',
    'BPH in my paddy': 'brown plant hopper',
    'brown planthoppers are back': 'brown plant hopper',
    'brown  plant-hopper': 'brown plant hopper',
    'red spider mites on brinjal': 'red spider',
    'jassids on okra': 'Cicadellidae',
    'green leafhoppers': 'Cicadellidae',
    'yellow stem borer in paddy': 'yellow rice borer',
    'white grubs in the bed': 'grub',
    'grasshoppers eat the leaves': 'Locustoidea',
    // The same pest twice, or a group beside its own name.
    'aphids, are aphids bad?': 'aphids',
    // Not in the pack: the plain name, never a similar pest of the pack.
    'whiteflies on tomato': 'whitefly',
    'white flies under the leaf': 'whitefly',
    'fall armyworm in maize': 'fall armyworm',
    'armyworms in my maize': 'armyworm',
    'stem borer in my paddy': 'stem borer',
    'fruit flies in the mango': 'fruit fly',
    'mealybugs on papaya': 'mealybug',
    // Ruled out beside the one that is meant.
    'not thrips, it is aphids': 'aphids',
  };
  found.forEach((message, name) {
    test('"$message"', () {
      final reading = readPestName(message);
      expect(reading.value, name);
      for (final span in reading.spans) {
        expect(message.substring(span.start, span.end), span.text);
      }
    });
  });

  final refused = <String, ReaderNote?>{
    '': null,
    'thrips or mealybugs?': ReaderNote.severalPests,
    'aphids and whitefly on my chilli': ReaderNote.severalPests,
    "it isn't thrips": ReaderNote.pestRuledOut,
    "I don't see any aphids": ReaderNote.pestRuledOut,
    'there are no thrips now': ReaderNote.pestRuledOut,
    'an aphid-resistant variety': null,
    // Ordinary words that look like pests or their parts.
    'earthworms are good for soil': null,
    'worm castings as fertilizer': null,
    'egg hoppers for breakfast': null,
    'a bug in the app': null,
    'I might fly to Jaffna': null,
    'the soil scale on the map': null,
    'trips to the field': null,
    'the army came to our village': null,
    'dig a borehole': null,
    'green bugs on the leaf': null,
    'plants are wanted here': null,
    'the grubby bucket': null,
    'insects on my crop': null,
  };
  refused.forEach((message, note) {
    test('"$message" names no single pest', () {
      final reading = readPestName(message);
      expect(reading.value, isNull);
      expect(reading.spans, isEmpty);
      expect(reading.notes, note == null ? isEmpty : {note});
    });
  });
}
