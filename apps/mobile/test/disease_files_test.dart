import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/android_photos.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/disease_files.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_soil_knowledge.dart';

/// The pack built by `knowledge_packs/tools`, when present. It is not
/// committed, so the tests that read it are skipped without it.
final _builtPack = Directory('../../knowledge_packs/build/disease');
final Object _needsPack =
    File('${_builtPack.path}/disease_pack.sqlite').existsSync()
    ? false
    : 'build the disease pack to run this';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('disease_files'));
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows cannot delete the pack while it is open.
    }
  });

  void place(String kind, String file, List<int> bytes) =>
      File('${root.path}/$kind/disease/$file')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);

  void placePack() {
    for (final file in ['disease_pack.sqlite', 'manifest.json']) {
      place('packs', file, File('${_builtPack.path}/$file').readAsBytesSync());
    }
  }

  Future<DiseaseFiles> open() =>
      openDiseaseFiles(root.path, readPhoto: (_) async => Uint8List(0));

  test('nothing installed: no agent, and nothing is wrong', () async {
    final files = await open();

    expect(files.services, isNull);
    expect(files.problems, isEmpty);
  });

  test('damaged guidance leaves the agent out, with a reason', () async {
    place('packs', 'disease_pack.sqlite', utf8.encode('not a database'));
    place('packs', 'manifest.json', utf8.encode('{}'));

    final files = await open();

    expect(files.services, isNull);
    expect(files.problems.single, startsWith('guidance: '));
  });

  test('guidance alone gives an agent that checks no photo', () async {
    placePack();

    final files = await open();

    expect(files.services, isNotNull);
    expect(files.services!.photoCheck, isNull);
    expect(files.problems, isEmpty);
  }, skip: _needsPack);

  test('a damaged or missing model keeps the guidance', () async {
    placePack();
    final manifest = File('../../ml/disease_classifier/manifest.json');
    place('models', 'manifest.json', manifest.readAsBytesSync());

    final missing = await open();
    place('models', 'disease_int8.tflite', [1, 2, 3]);
    final damaged = await open();

    for (final files in [missing, damaged]) {
      expect(files.services!.photoCheck, isNull);
      expect(files.problems.single, startsWith('photo model: '));
    }
  }, skip: _needsPack);

  test('the pack explains every label the model can name', () async {
    placePack();
    final files = await open();
    final manifest = jsonDecode(
      File('../../ml/disease_classifier/manifest.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final labels = (manifest['labelToVisualLabel']! as Map).values
        .cast<String>();

    final crops = await cropsForVisualLabels(files.services!.knowledge, labels);

    expect(crops.keys.toSet(), labels.toSet());
  }, skip: _needsPack);

  group('a whole question, with the real pack', () {
    Future<AssistantAnswer> ask(
      String question, {
      String? photo,
      String? plan,
    }) async {
      placePack();
      final services = (await open()).services!;
      final registrations = [diseaseRegistration(services: services)];
      final store = await openWorkflowStore(
        path: '${root.path}/workflow.db',
        registrations: registrations,
      );
      addTearDown(store.close);
      return AssistantTurnService(
        registrations: registrations,
        store: store,
        inputBuilder: TurnInputBuilder(
          dates: TurnDateReader(),
          locations: TurnLocationResolver(),
          soil: CropNamesOnly(),
        ),
        pollInterval: const Duration(milliseconds: 20),
        inference: plan == null ? null : _PlansOnly(plan),
        wholePlanPrompt: plan == null ? null : WholePlanPrompt(diseaseSpecs),
        namesDisease: (question, crop) =>
            namesDisease(services.knowledge, question, crop: crop),
      ).ask(AssistantRequest(question: question, photoReference: photo));
    }

    test('a named disease is answered from the pack', () async {
      final answer = await ask('How do I control bacterial wilt on my tomato?');

      expect(answer.text, contains('acterial wilt'));
    });

    test('a section the guide lacks is said to be missing', () async {
      final answer = await ask('How do I prevent early blight on my tomato?');

      expect(answer.text, isNull);
      expect(answer.notice, contains('has nothing on this for Tomato early'));
    });

    test('a question about control gets the listed products', () async {
      final answer = await ask('How do I control early blight on my tomato?');

      expect(answer.text, contains('Mancozeb 75% WG: 32 g in 16 litres'));
      expect(answer.text, contains('must be limited to three.'));
      expect(answer.text, contains('DOA Pesticide Recommendations 2019'));
    });

    test('a photo without the model is said not to be checked', () async {
      final answer = await ask(
        'What disease is on my tomato leaf?',
        photo: 'photo-1',
      );

      expect(answer.notice, contains('was not checked for plant diseases'));
      expect(answer.tasks.map((task) => task.operation), ['disease.identify']);
    });

    // What planner v1 writes for a disease question without a photo.
    const asksForPhoto = 'disease.identify(?, crop, question)';

    for (final (question, words) in [
      ('What can I spray for anthracnose on my capsicum?', 'nthracnose'),
      ('Is there a cure for spotted wilt on my tomato?', 'potted wilt'),
      ('How do I control late blight on my potato?', 'ate blight'),
    ]) {
      test('no photo is asked for: $question', () async {
        final answer = await ask(question, plan: asksForPhoto);

        expect(answer.planSource, PlanSource.languageModel);
        expect(answer.tasks.map((t) => t.operation), ['disease.lookup']);
        expect(answer.missingSlot, isNull);
        expect('${answer.text} ${answer.notice}', contains(words));
      });
    }

    for (final question in [
      'What is wrong with my tomato?',
      'My tomato leaves are yellow with brown spots. What is it?',
      'My tomato seedlings are falling over at the base.',
    ]) {
      test('a photo is still asked for: $question', () async {
        final answer = await ask(question, plan: asksForPhoto);

        expect(answer.status, AssistantStatus.needsInput);
        expect(answer.missingSlot, 'photo');
      });
    }

    test('a named disease without a crop asks for the crop', () async {
      final answer = await ask(
        'How do I stop late blight?',
        plan: asksForPhoto,
      );

      expect(answer.missingSlot, 'crop');
    });

    test('an attached photo is checked even if a disease is named', () async {
      final answer = await ask(
        'Is this late blight on my tomato?',
        photo: 'photo-1',
        plan: 'disease.identify(photo, crop, question)',
      );

      expect(answer.tasks.map((t) => t.operation), ['disease.identify']);
    });
  }, skip: _needsPack);

  group('AndroidPhotos', () {
    const channel = MethodChannel('croptimum/photo');
    void answer(Future<Object?> Function(MethodCall)? handler) => binding
        .defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
    tearDown(() => answer(null));

    test('reads a photo once', () async {
      var reads = 0;
      answer((call) async {
        expect(call.method, 'read');
        expect(call.arguments, {'reference': 'photo-1'});
        reads++;
        return Uint8List.fromList([0xFF, 0xD8, 0xFF]);
      });
      final photos = AndroidPhotos();

      await photos.bytes('photo-1');
      expect(await photos.bytes('photo-1'), hasLength(3));
      expect(reads, 1);
    });

    test('a photo that cannot be read is unavailable', () async {
      final unavailable = throwsA(
        isA<PortException>().having(
          (error) => error.code,
          'code',
          PortErrorCode.unavailable,
        ),
      );
      answer((_) async => throw PlatformException(code: 'unavailable'));
      await expectLater(AndroidPhotos().bytes('gone'), unavailable);
      answer(null);
      await expectLater(AndroidPhotos().bytes('gone'), unavailable);
    });
  });
}

/// Plans what it is given. Its wording is refused, so the checked text is used.
class _PlansOnly implements SlmInference {
  _PlansOnly(this.plan);

  final String plan;

  @override
  Future<SlmResult> infer(SlmRequest request) async => SlmSuccess(
    request.role == SlmRole.planner ? plan : '',
    const SlmMetrics(elapsed: Duration.zero, queue: Duration.zero),
  );
}
