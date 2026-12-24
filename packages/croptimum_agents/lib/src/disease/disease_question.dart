import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The crop a turn's crop name means for the disease guide, or null when the
/// guide does not cover it.
Crop? diseaseCrop(String name) =>
    switch (name.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), ' ')) {
      'tomato' || 'tomatoes' => Crop.tomato,
      'potato' || 'potatoes' => Crop.potato,
      'capsicum' ||
      'capsicums' ||
      'bell pepper' ||
      'bell peppers' ||
      'sweet pepper' ||
      'sweet peppers' ||
      'malu miris' => Crop.capsicum,
      _ => null,
    };

/// What an English [question] asks about a disease, by fixed words. A question
/// about several things, or none of them, asks for everything.
LookupAspect diseaseAspect(String question) {
  final asked = [
    for (final MapEntry(key: aspect, value: words) in _aspectWords.entries)
      if (words.hasMatch(question)) aspect,
  ];
  if (asked.isEmpty &&
      (_whatToDo.hasMatch(question) || asksForChemical(question))) {
    return LookupAspect.control;
  }
  return asked.length == 1 ? asked.single : LookupAspect.all;
}

/// Whether [question] asks for a chemical.
bool asksForChemical(String question) => _chemical.hasMatch(question);

/// Whether [question] asks how to treat or control a disease. Products and
/// doses are given only then, as the cloud agent does.
bool asksForTreatment(String question) =>
    asksForChemical(question) ||
    _aspectWords[LookupAspect.control]!.hasMatch(question);

final _aspectWords = {
  LookupAspect.symptoms: _words(
    r'symptoms?|signs?|looks?\s+like|recogni[sz]e|identify',
  ),
  LookupAspect.cause: _words(r'causes?|caused|why|spreads?|spreading'),
  LookupAspect.prevention: _words(r'prevent\w*|avoid\w*|protect\w*'),
  LookupAspect.control: _words(
    r'controls?|controlling|treat\w*|cures?|manag\w*|get\s+rid|stop',
  ),
};
final _whatToDo = _words(r'(?:how|what)\s+(?:do|can|should|must)\s+(?:i|we)');
final _chemical = _words(
  r'fungicides?|pesticides?|insecticides?|chemicals?|spray\w*|dos(?:es?|age)',
);

RegExp _words(String pattern) =>
    RegExp('\\b(?:$pattern)\\b', caseSensitive: false);

/// The diseases an English question names. [topic] is the name as written when
/// there is exactly one.
typedef NamedDiseases = ({List<Subject> subjects, String? topic});

/// Finds the diseases [question] names, asking [resolve] what a name means.
///
/// The pack finds a name from any of its words, so "yellow" alone would find
/// yellow leaf curl virus. A farmer who describes yellow leaves has not named
/// a disease. So this reader can miss a name but must not make one up:
///
/// - the words tried must include one that names a disease, such as "blight";
/// - a word that also describes damage, such as "wilt" or "spots", counts only
///   beside another word that is not the crop;
/// - the word before the name must be an ordinary one. "Halo blight" is then
///   not taken for "blight", nor "not early blight" for early blight.
Future<NamedDiseases> readDiseaseNames(
  String question,
  Future<SubjectResolution> Function(String topic) resolve,
) async {
  final subjects = <String, Subject>{};
  final topics = <String>[];
  var certain = true;
  for (final part in question.toLowerCase().split(_sentencePart)) {
    final words = [
      for (final match in _word.allMatches(part))
        _singular[match[0]!] ?? match[0]!,
    ];
    var start = 0;
    while (start < words.length) {
      var next = start + 1;
      if (start == 0 || _ordinary.contains(words[start - 1])) {
        final longest = (words.length - start).clamp(1, _longestName);
        for (var length = longest; length > 0; length--) {
          final name = words.sublist(start, start + length);
          if (!_mayName(name)) continue;
          final topic = name.join(' ');
          final found = switch (await resolve(topic)) {
            Resolved(:final subject) => [subject],
            Ambiguous(:final subjects) => subjects,
            NotFound() => const <Subject>[],
          }.where((subject) => !subject.isHealthy).toList();
          if (found.isEmpty) continue;
          if (found.length > 1) certain = false;
          for (final subject in found) {
            subjects[subject.subjectId] = subject;
          }
          topics.add(topic);
          next = start + length;
          break;
        }
      }
      start = next;
    }
  }
  return (
    subjects: subjects.values.toList(),
    topic: certain && subjects.length == 1 ? topics.first : null,
  );
}

/// Whether an English [question] names a disease [knowledge] has guidance on.
/// Without a [crop], a disease of any crop in the guide counts.
///
/// Throws what [DiseaseKnowledge.resolve] throws.
Future<bool> namesDisease(
  DiseaseKnowledge knowledge,
  String question, {
  String? crop,
}) async {
  final known = crop == null ? null : diseaseCrop(crop);
  if (crop != null && known == null) return false;
  for (final each in known == null ? Crop.values : [known]) {
    final named = await readDiseaseNames(
      question,
      (topic) => knowledge.resolve(topic, each),
    );
    if (named.subjects.isNotEmpty) return true;
  }
  return false;
}

bool _mayName(List<String> words) {
  // An ordinary word at an end is not part of the name, except the crop.
  if (_ordinary.contains(words.last) ||
      (_ordinary.contains(words.first) && !_crops.contains(words.first))) {
    return false;
  }
  if (words.any(_names.contains)) {
    // "Leaf virus" describes; the pack would find one virus with "leaf".
    return !words.contains('virus') ||
        words.length == 1 ||
        words.any((word) => word != 'virus' && !_plantParts.contains(word));
  }
  // Both words describe damage, but together they are the virus's name.
  if (words.join(' ').contains('spotted wilt')) return true;
  final damage = words.where(_damage.contains);
  if (damage.isEmpty) return false;
  return words.any(
    (word) =>
        !_damage.contains(word) &&
        !_ordinary.contains(word) &&
        (!_plantParts.contains(word) || damage.any(_damageOfPart.contains)),
  );
}

const _longestName = 5;
final _sentencePart = RegExp(r'[.,;:?!()\n"]+');
final _word = RegExp(r"[\p{L}\p{M}\p{N}']+", unicode: true);

const _singular = {
  'blights': 'blight',
  'cankers': 'canker',
  'mildews': 'mildew',
  'rots': 'rot',
  'scabs': 'scab',
  'spots': 'spot',
  'viruses': 'virus',
  'wilts': 'wilt',
};

/// Words that name a disease or its cause by themselves.
const _names = {
  'alternaria', 'anthracnose', 'blight', 'canker', 'choanephora', //
  'cladosporium', 'clavibacter', 'cmv', 'colletotrichum', 'corynespora',
  'ctv', 'leveillula', 'mosaic', 'passalora', 'phytophthora', 'plrv',
  'pythium', 'ralstonia', 'rhizoctonia', 'scab', 'sclerotium', 'septoria',
  'spongospora', 'tomv', 'tswv', 'tylcv', 'virus', 'xanthomonas',
};

/// Words that name a disease only together with another one.
const _damage = {
  'curl', 'curly', 'damping', 'mildew', 'mite', 'mites', 'mold', 'mould', //
  'roll', 'rot', 'scurf', 'spot', 'spotted', 'wilt',
};

/// Damage that a plant part turns into a name: "leaf spot", "fruit rot".
const _damageOfPart = {'curl', 'mold', 'mould', 'roll', 'rot', 'spot'};

const _plantParts = {
  'collar', 'flower', 'fruit', 'leaf', 'leaves', 'plant', 'plants', 'root', //
  'seedling', 'stem', 'tuber',
};

const _crops = {
  'tomato', 'tomatoes', 'potato', 'potatoes', 'capsicum', 'pepper', //
  'peppers',
};

/// Words that may stand before a disease name without changing it.
const _ordinary = {
  ..._crops,
  'a', 'about', 'against', 'an', 'and', 'any', 'are', 'avoid', 'be', 'by', //
  'called', 'can', 'cause', 'causes', 'control', 'controlling', 'controls',
  'cure', 'cures', 'kill', 'kills', 'stops', 'treats',
  'disease', 'diseases', 'do', 'does', 'find', 'fight', 'for', 'from', 'get',
  'getting', 'gets', 'got', 'had', 'handle', 'has', 'have', 'having', 'how',
  'i', 'identify', 'if', 'in', 'into', 'is', 'it', "it's", 'like', 'manage',
  'managing', 'maybe', 'my', 'named', 'of', 'on', 'or', 'our', 'possible',
  'prevent', 'preventing', 'recognise', 'recognize', 'some', 'stop',
  'stopping', 'suspect', 'tell', 'that', 'the', 'their', 'there', 'think',
  'this', 'to', 'treat', 'treating', 'was', 'what', "what's", 'when', 'why',
  'with', 'your',
};
