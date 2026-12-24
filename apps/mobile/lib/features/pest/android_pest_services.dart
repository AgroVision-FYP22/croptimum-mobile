import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/services.dart';

import '../../app/android_photos.dart';

final class AndroidPestServices implements PestVision, PestKnowledge {
  const AndroidPestServices([
    this.channel = const MethodChannel('croptimum/pest'),
  ]);

  final MethodChannel channel;

  Future<bool> available() async {
    try {
      return await channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<PestPhoto?> pickPhoto() async {
    final reference = await AndroidPhotos().pick();
    return reference == null ? null : PestPhoto(reference);
  }

  @override
  Future<PestVisionResult> classify(PestPhoto photo) async {
    try {
      final result = _map(
        await channel.invokeMethod<Object?>('classify', {
          'reference': photo.reference,
        }),
      );
      final candidates = _list(result['candidates']).map((value) {
        final candidate = _map(value);
        return PestCandidate(
          id: _classId(candidate['id']),
          label: _text(candidate['label']),
          groupOnly: _bool(candidate['groupOnly']),
          score: _number(candidate['score'], 0, 1),
        );
      }).toList();
      if (candidates.length != 3 ||
          candidates.map((candidate) => candidate.id).toSet().length != 3 ||
          candidates[0].score < candidates[1].score ||
          candidates[1].score < candidates[2].score) {
        throw const FormatException('Invalid pest candidate order');
      }
      final votes = result['agreement'];
      if (votes is! int || votes < 0 || votes > 10) {
        throw const FormatException('Invalid reference votes');
      }
      return PestVisionResult.scored(
        candidates: candidates,
        closestClassId: _classId(result['closestClassId']),
        similarity: _number(result['similarity'], -1.00001, 1.00001),
        agreement: votes,
      );
    } on PlatformException catch (error) {
      return PestVisionResult.rejected(switch (error.code) {
        'unsuitable_photo' => PestVisionFailure.unsuitablePhoto,
        'unavailable' => PestVisionFailure.unavailable,
        _ => PestVisionFailure.failed,
      });
    } on MissingPluginException {
      return const PestVisionResult.rejected(PestVisionFailure.unavailable);
    } on FormatException {
      return const PestVisionResult.rejected(PestVisionFailure.failed);
    }
  }

  @override
  Future<PestEvidence?> byClass(int classId, String question) =>
      _readKnowledge(() async {
        final payload = await channel.invokeMethod<Object?>('findByClass', {
          'id': classId,
          'question': question,
        });
        final evidence = _evidence(payload);
        if (evidence != null && evidence.classId != classId) {
          throw const FormatException('Pest evidence ID mismatch');
        }
        return evidence;
      });

  @override
  Future<PestNamedEvidence> byName(String name, String question) =>
      _readKnowledge(() async {
        final payload = _map(
          await channel.invokeMethod<Object?>('findByName', {
            'name': name,
            'question': question,
          }),
        );
        final found = _bool(payload['nameFound']);
        final evidence = _evidence(payload['evidence']);
        if (!found && evidence != null) {
          throw const FormatException('Unexpected pest evidence');
        }
        return PestNamedEvidence(nameFound: found, evidence: evidence);
      });

  Future<T> _readKnowledge<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      throw error.code == 'unavailable'
          ? PestKnowledgeFailure.unavailable
          : PestKnowledgeFailure.failed;
    } on MissingPluginException {
      throw PestKnowledgeFailure.unavailable;
    } on FormatException {
      throw PestKnowledgeFailure.failed;
    }
  }

  PestEvidence? _evidence(Object? value) {
    if (value == null) return null;
    final map = _map(value);
    final passages = _list(map['passages']).map((row) {
      final passage = _map(row);
      final id = passage['id'];
      if (id is! int || id < 1) throw const FormatException('Passage ID');
      return PestPassage(
        id: id,
        section: _text(passage['section']),
        text: _text(passage['text']),
      );
    }).toList();
    final version = _text(map['packVersion']);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(version) ||
        passages.length > 2 ||
        passages.map((passage) => passage.id).toSet().length !=
            passages.length ||
        passages.any((passage) => passage.text.runes.length > 420)) {
      throw const FormatException('Invalid offline evidence');
    }
    return PestEvidence(
      classId: _classId(map['classId']),
      label: _text(map['label']),
      document: _text(map['document']),
      packVersion: version,
      retrievedAt: DateTime.now().toUtc(),
      passages: passages,
    );
  }
}

Map<Object?, Object?> _map(Object? value) {
  if (value is Map<Object?, Object?>) return value;
  throw const FormatException('Expected a map');
}

List<Object?> _list(Object? value) {
  if (value is List<Object?>) return value;
  throw const FormatException('Expected a list');
}

String _text(Object? value) {
  if (value is String && value.trim().isNotEmpty) return value;
  throw const FormatException('Expected text');
}

bool _bool(Object? value) {
  if (value is bool) return value;
  throw const FormatException('Expected a boolean');
}

int _classId(Object? value) {
  if (value is int && value >= 0 && value < 102) return value;
  throw const FormatException('Invalid pest ID');
}

double _number(Object? value, double min, double max) {
  if (value is num && value.isFinite && value >= min && value <= max) {
    return value.toDouble();
  }
  throw const FormatException('Invalid score');
}
