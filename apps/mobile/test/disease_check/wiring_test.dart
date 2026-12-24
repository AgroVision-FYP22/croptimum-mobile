import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/disease_files.dart';
import 'package:flutter_test/flutter_test.dart';

/// Maps the labels it is given and no others.
final class _MappedLabels implements DiseaseKnowledge {
  _MappedLabels(this.subjects);

  final Map<String, Crop> subjects;

  @override
  Future<Subject?> subjectForVisualLabel(String visualLabel) async {
    final crop = subjects[visualLabel];
    if (crop == null) return null;
    return Subject(
      subjectId: visualLabel,
      crop: crop,
      displayName: visualLabel,
      isPest: false,
      isHealthy: false,
      hasVisualClass: true,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('only subjectForVisualLabel is used');
}

void main() {
  test('gives the crop of every label the pack knows', () async {
    final knowledge = _MappedLabels({
      'Tomato___Early_blight': Crop.tomato,
      'Potato___healthy': Crop.potato,
    });

    final crops = await cropsForVisualLabels(knowledge, [
      'Tomato___Early_blight',
      'Potato___healthy',
    ]);

    expect(crops, {
      'Tomato___Early_blight': Crop.tomato,
      'Potato___healthy': Crop.potato,
    });
  });

  test('fails, naming each label the pack has no subject for', () async {
    final knowledge = _MappedLabels({'Tomato___Early_blight': Crop.tomato});

    await expectLater(
      cropsForVisualLabels(knowledge, [
        'Tomato___Early_blight',
        'Tomato___Unknown_a',
        'Potato___Unknown_b',
      ]),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('Tomato___Unknown_a'), contains('Potato___Unknown_b')),
        ),
      ),
    );
  });
}
