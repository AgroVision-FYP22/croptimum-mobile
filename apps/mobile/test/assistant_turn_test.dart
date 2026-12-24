import 'dart:io';
import 'dart:convert';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_mobile/app/assistant_text.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/geolocator_phone_location.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/assistant_fixtures.dart';

/// Whole questions through the real turn service: inputs, planning (the
/// scripted model, or keywords), validation, placement, the durable store,
/// the agents, the Synthesizer and the Judge. Only the network, the pest
/// model and the phone are fakes.
void main() {
  late Directory dir;
  late String path;
  late DurableWorkflowStateStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('croptimum_assistant_');
    path = '${dir.path}${Platform.pathSeparator}workflow.db';
  });

  tearDown(() async {
    await store.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // A SQLite file can stay locked for a moment on Windows.
    }
  });

  Future<_Rig> rig({
    FakeWeatherHttp? http,
    PhoneLocationSource? phone,
    SlmInference? model,
    ImplementationReadiness? readiness,
    PestVisionResult? vision,
    Duration turnTimeout = const Duration(minutes: 2),
    bool trained = false,
    bool wholePlan = false,
    bool soil = false,
    AgentRegistration? extra,
  }) async {
    final fakeHttp = http ?? FakeWeatherHttp();
    final now = DateTime.now;
    final registrations = [
      ...defaultRegistrations(
        weather: WeatherForecastWorker(
          forecastSource: OpenMeteoForecastSource(
            get: fakeHttp.get,
            clock: now,
          ),
          clock: now,
        ),
        pest: PestAgent(
          FakeVision(vision ?? confidentVision),
          FakeKnowledge(cutwormEvidence),
        ),
        soilKnowledge: soil ? _SoilGuide() : null,
        soilMap: soil ? _SoilMap() : null,
      ),
      ?extra,
    ];
    store = await openWorkflowStore(path: path, registrations: registrations);
    final errors = <Object>[];
    final service = AssistantTurnService(
      registrations: registrations,
      store: store,
      inputBuilder: TurnInputBuilder(
        dates: TurnDateReader(clock: now),
        locations: TurnLocationResolver(phone: phone, clock: now),
      ),
      inference: model,
      readiness: readiness,
      retryDelay: Duration.zero,
      pollInterval: const Duration(milliseconds: 20),
      turnTimeout: turnTimeout,
      trainedPrompt: trained
          ? TrainedPlannerPrompt(
              trainedPlannerChoices([...declaredOperations, ...?extra?.specs]),
            )
          : null,
      wholePlanPrompt: wholePlan
          ? WholePlanPrompt([...declaredOperations, ...?extra?.specs])
          : null,
      onRunnerError: (op, error, stack) => errors.add(error),
    );
    return _Rig(service, fakeHttp, errors);
  }

  group('planning with the language model', () {
    test(
      'sees every topic and the question, and the plan built from it runs',
      () async {
        final seen = <String>[];
        final roles = <SlmRole>[];
        final model = scriptedModel((request) {
          roles.add(request.role);
          if (request.role == SlmRole.synthesizer) {
            return (jsonDecode(request.input) as Map)['checkedFindings']
                as String;
          }
          if (request.role == SlmRole.judge) return 'PASS';
          seen.add('${request.instructions}\n${request.input}');
          return 'weather';
        });
        final r = await rig(model: model, phone: FakePhone(kandy));

        final answer = await r.service.ask(
          const AssistantRequest(question: 'Will it rain tomorrow?'),
        );

        expect(answer.status, AssistantStatus.answered, reason: _why(answer));
        expect(answer.planSource, PlanSource.languageModel);
        expect(seen, hasLength(1), reason: 'one planning call');
        expect(roles, [SlmRole.planner, SlmRole.synthesizer, SlmRole.judge]);
        final prompt = seen.single;
        for (final topic in plannerTopics) {
          expect(prompt, contains('- ${topic.name}: '));
        }
        expect(prompt, endsWith('"Will it rain tomorrow?"'));
        expect(answer.tasks.single.operation, 'weather.forecast');
        expect(answer.text, contains('Forecast rain for $tomorrow: 3.2 mm.'));
      },
    );

    test('rejected output falls back to the keyword plan', () async {
      final outputs = [
        'not json at all',
        // A topic the app cannot serve.
        'price',
      ];
      for (final output in outputs) {
        final r = await rig(
          model: scriptedModel(
            (request) => switch (request.role) {
              SlmRole.planner => output,
              SlmRole.synthesizer =>
                (jsonDecode(request.input) as Map)['checkedFindings'] as String,
              SlmRole.judge => 'PASS',
            },
          ),
          phone: FakePhone(kandy),
        );
        final answer = await r.service.ask(
          const AssistantRequest(question: 'rain tomorrow'),
        );

        expect(answer.status, AssistantStatus.answered, reason: output);
        expect(answer.planSource, PlanSource.keywords, reason: output);
        await store.close();
        File(path).deleteSync();
      }
    });

    test('a date the app cannot read makes the app ask', () async {
      final r = await rig(
        model: scriptedModel((_) => 'weather'),
        phone: FakePhone(kandy),
      );

      final answer = await r.service.ask(
        const AssistantRequest(question: 'rain next week'),
      );

      expect(answer.status, AssistantStatus.needsInput);
      expect(answer.missingSlot, 'date');
      expect(answer.planSource, PlanSource.languageModel);
      expect(answer.tasks, isEmpty);
      expect(r.http.forecastCalls, 0);
    });

    test('a plan that uses an empty slot is turned into a question', () async {
      final r = await rig(
        model: scriptedModel((_) => 'weather'),
        phone: FakePhone(null),
      );

      final answer = await r.service.ask(
        const AssistantRequest(question: 'will it rain tomorrow'),
      );

      expect(answer.status, AssistantStatus.needsInput);
      expect(answer.missingSlot, 'location');
      expect(r.http.forecastCalls, 0);
    });
  });

  // Not `scriptedModel`: it counts a character as a token, so two operation
  // names would not fit the Planner's limit.
  SlmInference replying(String choices, [List<SlmRequest>? planning]) =>
      _Replying((request) {
        if (request.role == SlmRole.planner) planning?.add(request);
        return switch (request.role) {
          SlmRole.planner => choices,
          SlmRole.synthesizer =>
            (jsonDecode(request.input) as Map)['checkedFindings'] as String,
          SlmRole.judge => 'PASS',
        };
      });

  group('planning whole plans', () {
    test('the prompt is the one the adapter was trained on', () {
      // Its app rows use this list word for word. After changing an operation,
      // measure the adapter again; the format itself is tested in
      // croptimum_orchestration.
      expect(
        WholePlanPrompt(declaredOperations).instructions,
        'Write the plan for a user\'s message, using only these operations:\n'
        '- weather.forecast(Location, Date) -> Forecast: Forecast rain and temperature for a place and a day.\n'
        '- pest.identify(Photo, Question?) -> PestFinding: Identify an insect or other pest on a crop or in storage from a photo, and what to do about it.\n'
        '- pest.lookup(PestName, Question?) -> PestFinding: What to do about a pest whose name is known.\n'
        '- soil.fertilizer(Crop, Location?, Area?, FertilizerConditions?) -> SoilFinding: How much fertilizer a crop needs and when, from Department of Agriculture tables.\n'
        '- soil.profile(Location, Crop?) -> SoilFinding: Soil type and agro-ecological zone of a place, from the soil map.\n'
        '- soil.test(Crop, SoilTest) -> SoilFinding: Explain a measured soil pH number for a crop and the lime it needs.\n'
        '- soil.guidance(Question, Crop?) -> SoilFinding: Answer a question about soil care, such as compost, liming, organic matter or missing nutrients.\n'
        'Reply with the operations the message needs, separated by "; ". Give every input in order: a name from INPUTS, @1 for the result of the first operation in your reply (@2 for the second), - to leave an optional input empty, or ? for a required input that is missing. If no operation fits, reply none. Reply with nothing else.',
      );
    });

    test('the model sees the filled inputs, and its plan runs', () async {
      final planning = <SlmRequest>[];
      final r = await rig(
        model: replying('weather.forecast(location, date)', planning),
        wholePlan: true,
      );
      final answer = await r.service.ask(
        const AssistantRequest(question: 'Will it rain in Kandy tomorrow?'),
      );
      expect(answer.status, AssistantStatus.answered, reason: _why(answer));
      expect(answer.planSource, PlanSource.languageModel);
      expect(answer.tasks.single.operation, 'weather.forecast');
      expect(
        planning.single.input,
        'INPUTS: question:Question, location:Location "Kandy", '
        'date:Date "tomorrow", '
        'fertilizer_conditions:FertilizerConditions\n'
        'MESSAGE:\nWill it rain in Kandy tomorrow?\nPLAN:',
      );
    });

    test('a result reaches the operation the model connected it to', () async {
      final runs = <TaskInvocation>[];
      final extra = _waterRegistration(
        also: const [
          InputPortSpec(
            name: 'forecast',
            type: forecastValueType,
            required: false,
          ),
        ],
        onRun: runs.add,
      );
      for (final (output, type) in [
        (
          'weather.forecast(location, date); water.plan(question, @1)',
          forecastValueType,
        ),
        ('weather.forecast(location, date); water.plan(question, -)', null),
      ]) {
        runs.clear();
        final r = await rig(
          model: replying(output),
          phone: FakePhone(kandy),
          wholePlan: true,
          extra: extra,
        );
        final answer = await r.service.ask(
          const AssistantRequest(question: 'rain tomorrow, and watering'),
        );
        expect(answer.planSource, PlanSource.languageModel);
        expect(
          [for (final task in answer.tasks) task.operation],
          ['weather.forecast', 'water.plan'],
        );
        expect(runs.first.inputs['forecast']?.type, type, reason: output);
        await store.close();
        File(path).deleteSync();
      }
    });

    test('a pest named in the message is looked up without a photo', () async {
      for (final (question, name, answered) in [
        (
          'Black cutworms cut my seedlings, what do I do?',
          'black cutworm',
          true,
        ),
        ('Mealybugs on my papaya, what do I do?', 'mealybug', false),
      ]) {
        final planning = <SlmRequest>[];
        final r = await rig(
          model: replying('pest.lookup(pest_name, question)', planning),
          wholePlan: true,
        );
        final answer = await r.service.ask(
          AssistantRequest(question: question),
        );
        expect(planning.single.input, contains('pest_name:PestName "'));
        expect(answer.inputs.values['pest_name']!.value, name);
        expect(answer.tasks.single.operation, 'pest.lookup');
        final said = '${answer.text} ${answer.notice}';
        expect(
          said,
          contains(
            answered
                ? 'Larvae can clip young seedlings'
                : 'No written guidance was found for this pest.',
          ),
          reason: _why(answer),
        );
        await store.close();
        File(path).deleteSync();
      }
    });

    test('a missing input is asked for', () async {
      for (final (output, slot) in [
        ('pest.identify(?, question)', 'photo'),
        ('soil.fertilizer(?, -, -, -)', 'crop'),
        ('pest.lookup(?, question)', 'pest_name'),
      ]) {
        final r = await rig(
          model: replying(output),
          wholePlan: true,
          soil: true,
        );
        final answer = await r.service.ask(
          const AssistantRequest(question: 'help me'),
        );
        expect(answer.status, AssistantStatus.needsInput, reason: output);
        expect(answer.missingSlot, slot, reason: output);
        expect(answer.planSource, PlanSource.languageModel, reason: output);
        await store.close();
        File(path).deleteSync();
      }
    });

    test('an agent that is not installed is named, not dropped', () async {
      final r = await rig(
        model: replying(
          'weather.forecast(location, date); soil.guidance(question, -)',
        ),
        phone: FakePhone(kandy),
        wholePlan: true,
      );
      final answer = await r.service.ask(
        const AssistantRequest(question: 'Rain tomorrow? And compost?'),
      );
      expect(answer.status, AssistantStatus.partial, reason: _why(answer));
      expect(answer.notice, contains('compost and soil care'));
    });

    test('none is final, and a broken plan falls back to keywords', () async {
      for (final (output, source, tasks) in [
        ('none', PlanSource.languageModel, 0),
        ('weather.forecast(@1, date)', PlanSource.keywords, 1),
      ]) {
        final r = await rig(
          model: replying(output),
          phone: FakePhone(kandy),
          wholePlan: true,
        );
        final answer = await r.service.ask(
          const AssistantRequest(question: 'rain tomorrow'),
        );
        expect(answer.planSource, source, reason: output);
        expect(answer.tasks, hasLength(tasks), reason: output);
        await store.close();
        File(path).deleteSync();
      }
    });
  });

  group('planning with the trained adapter\'s format', () {
    test('one call plans the served operation and names the other', () async {
      final planning = <SlmRequest>[];
      final r = await rig(
        model: replying('weather and soilguidance', planning),
        phone: FakePhone(kandy),
        trained: true,
      );

      final answer = await r.service.ask(
        const AssistantRequest(
          question: 'Will it rain tomorrow? And how do I make compost?',
        ),
      );

      expect(answer.status, AssistantStatus.partial, reason: _why(answer));
      expect(answer.planSource, PlanSource.languageModel);
      expect(answer.tasks.single.operation, 'weather.forecast');
      expect(answer.text, contains('Forecast rain for $tomorrow'));
      expect(
        answer.notice,
        'This app cannot answer about this yet: compost and soil care.',
      );
      expect(
        planning.single.input,
        'MESSAGE:\nWill it rain tomorrow? And how do I make compost?\n'
        'Topics:',
      );
    });

    test('two operations of the soil agent both run', () async {
      final r = await rig(
        model: replying('soilguidance and soilprofile'),
        phone: FakePhone(kandy),
        trained: true,
        soil: true,
      );
      final answer = await r.service.ask(
        const AssistantRequest(question: 'What soil is here? And compost?'),
      );
      expect(answer.status, AssistantStatus.answered, reason: _why(answer));
      expect(
        {for (final task in answer.tasks) task.operation: task.state},
        {
          'soil.profile': TaskState.succeeded,
          'soil.guidance': TaskState.succeeded,
        },
      );
      expect(answer.notice, isNull);
    });

    test('a missing photo or crop is asked for', () async {
      for (final (output, slot) in [
        ('pest', 'photo'),
        ('soilfertilizer', 'crop'),
      ]) {
        final r = await rig(model: replying(output), trained: true, soil: true);
        final answer = await r.service.ask(
          const AssistantRequest(question: 'help me'),
        );
        expect(answer.status, AssistantStatus.needsInput, reason: output);
        expect(answer.missingSlot, slot, reason: output);
        await store.close();
        File(path).deleteSync();
      }
    });

    test('a fully served question is answered without a notice', () async {
      final r = await rig(
        model: replying('weather'),
        phone: FakePhone(kandy),
        trained: true,
      );
      final answer = await r.service.ask(
        const AssistantRequest(question: 'Will it rain tomorrow?'),
      );
      expect(answer.status, AssistantStatus.answered, reason: _why(answer));
      expect(answer.notice, isNull);
    });

    test(
      'the uncovered operation is named when an input is missing too',
      () async {
        final r = await rig(
          model: replying('weather and soilguidance'),
          trained: true,
        );
        final answer = await r.service.ask(
          const AssistantRequest(question: 'rain tomorrow, and compost'),
        );
        expect(answer.status, AssistantStatus.needsInput);
        expect(answer.missingSlot, 'location');
        expect(answer.notice, startsWith('Where is the field?'));
        expect(answer.notice, endsWith('yet: compost and soil care.'));
      },
    );

    test('a decline is final, whatever the keywords say', () async {
      for (final (output, status, notice) in [
        (
          'none',
          AssistantStatus.needsInput,
          'You can ask about: the weather; pests.',
        ),
        ('price', AssistantStatus.abstained, 'market prices'),
      ]) {
        final r = await rig(
          model: replying(output),
          phone: FakePhone(kandy),
          trained: true,
        );
        final answer = await r.service.ask(
          const AssistantRequest(question: 'rain tomorrow'),
        );
        expect(answer.status, status, reason: output);
        expect(answer.notice, contains(notice), reason: output);
        expect(answer.planSource, PlanSource.languageModel, reason: output);
        expect(answer.tasks, isEmpty, reason: output);
        expect(r.http.forecastCalls, 0, reason: output);
        await store.close();
        File(path).deleteSync();
      }
    });

    test('invalid output or a failed model falls back to keywords', () async {
      for (final model in [
        replying('weather and weather'),
        scriptedModel((_) => throw StateError('no model')),
        null,
      ]) {
        final r = await rig(
          model: model,
          phone: FakePhone(kandy),
          trained: true,
        );
        final answer = await r.service.ask(
          const AssistantRequest(question: 'rain tomorrow'),
        );
        expect(answer.planSource, PlanSource.keywords);
        expect(answer.tasks.single.operation, 'weather.forecast');
        await store.close();
        File(path).deleteSync();
      }
    });

    test('a photo is still identified, with or without words', () async {
      for (final (question, calls) in [('', 0), ('what is this?', 1)]) {
        final planning = <SlmRequest>[];
        final r = await rig(model: replying('none', planning), trained: true);
        final answer = await r.service.ask(
          AssistantRequest(
            question: question,
            photoReference: 'file:///photos/1.jpg',
          ),
        );
        expect(answer.status, AssistantStatus.answered, reason: _why(answer));
        expect(answer.tasks.single.operation, 'pest.identify');
        expect(planning, hasLength(calls));
        await store.close();
        File(path).deleteSync();
      }
    });

    test('a photo sent about a disease gets no pest name', () async {
      for (final wholePlan in [false, true]) {
        final r = await rig(
          model: replying('none', []),
          trained: !wholePlan,
          wholePlan: wholePlan,
        );
        final answer = await r.service.ask(
          const AssistantRequest(
            question: 'Is this a disease on my chilli?',
            photoReference: 'file:///photos/1.jpg',
          ),
        );
        expect(answer.status, AssistantStatus.abstained);
        expect(answer.tasks, isEmpty);
        expect(answer.notice, contains('plant diseases'));
        await store.close();
        File(path).deleteSync();
      }
    });

    test('a missing pack does not change the prompt', () async {
      final planning = <SlmRequest>[];
      for (final soil in [true, false]) {
        final r = await rig(
          model: replying('none', planning),
          trained: true,
          soil: soil,
        );
        await r.service.ask(const AssistantRequest(question: 'hello'));
        await store.close();
        File(path).deleteSync();
      }
      expect(planning, hasLength(2));
      expect(planning[0].instructions, contains('- soilfertilizer: '));
      expect(planning[1].instructions, planning[0].instructions);
      expect(planning[1].outputGrammar, planning[0].outputGrammar);
    });

    test('a newly registered agent is offered and planned', () async {
      final planning = <SlmRequest>[];
      final r = await rig(
        model: replying('water', planning),
        trained: true,
        extra: _waterRegistration(),
      );
      final answer = await r.service.ask(
        const AssistantRequest(question: 'When do I water my beans?'),
      );
      expect(
        planning.single.instructions,
        contains('\n- water: when to water a crop\n'),
      );
      expect(planning.single.outputGrammar, contains('| "water" ('));
      expect(answer.planSource, PlanSource.languageModel);
      expect(answer.tasks.single.operation, 'water.plan');
      expect(r.errors, hasLength(1), reason: 'its runner was called');
    });

    test('every trained choice has a name in every language', () {
      for (final locale in ['en-LK', 'si-LK', 'ta-LK']) {
        for (final choice in trainedPlannerChoices(declaredOperations)) {
          expect(
            AssistantText.notCovered([choice.name], locale),
            // Without a label the Planner name itself is shown.
            isNot(anyOf(contains('{'), endsWith(': ${choice.name}.'))),
          );
        }
      }
    });
  });

  group('a weather question', () {
    test('is answered end to end, with a note about the district', () async {
      final r = await rig();

      final answer = await r.service.ask(
        const AssistantRequest(question: 'Will it rain in Kandy tomorrow?'),
      );

      expect(answer.status, AssistantStatus.answered, reason: _why(answer));
      expect(answer.planSource, PlanSource.keywords);
      expect(answer.text, startsWith('Forecast rain for $tomorrow: 3.2 mm.'));
      expect(answer.text, contains('Expected temperature: 23 to 30.4'));
      expect(
        answer.text,
        contains('taken from the town or district you named'),
      );
      expect(r.http.forecastCalls, 1);
      final task = answer.tasks.single;
      expect(task.operation, 'weather.forecast');
      expect(task.label, 'Weather');
      expect(task.state, TaskState.succeeded);
      expect(task.summary, 'Done');
      expect(task.findings.first, startsWith('Forecast rain for'));
      expect(r.errors, isEmpty);
    });

    test('uses the location of the phone when no place is named', () async {
      final phone = FakePhone(kandy);
      final r = await rig(phone: phone);

      final answer = await r.service.ask(
        const AssistantRequest(question: 'rain today?'),
      );

      expect(answer.status, AssistantStatus.answered);
      expect(phone.calls, 1);
      expect(answer.text, isNot(contains('town or district')));
      expect(answer.text, contains('Forecast rain for $today'));
      expect(r.http.lastQuery['latitude'], '7.29');
    });

    test('is answered in Sinhala and Tamil', () async {
      for (final locale in ['si-LK', 'ta-LK']) {
        final r = await rig();
        final answer = await r.service.ask(
          AssistantRequest(question: 'rain in Kandy tomorrow', locale: locale),
        );

        expect(answer.status, AssistantStatus.answered, reason: locale);
        expect(answer.text, contains(tomorrow), reason: locale);
        expect(answer.text, isNot(contains('Forecast')), reason: locale);
        expect(answer.tasks.single.label, isNot('Weather'), reason: locale);
        await store.close();
        File(path).deleteSync();
      }
    });

    test('the finished turn is kept in the durable store', () async {
      final r = await rig();

      final answer = await r.service.ask(
        const AssistantRequest(question: 'rain in Galle tomorrow'),
      );

      final snapshot = await store.readSnapshot(answer.turnId, 1);
      expect(snapshot.outcome!.finalText, answer.text);
      expect(await store.unfinishedTurns(), isEmpty);
    });

    test('a span of days is answered for one day, and says so', () async {
      final r = await rig(phone: FakePhone(kandy));

      final answer = await r.service.ask(
        const AssistantRequest(question: 'rain this week?'),
      );

      expect(answer.status, AssistantStatus.answered);
      expect(answer.text, contains('Only one day is covered.'));
      expect(answer.text, contains('Forecast rain for $today'));
    });

    test('a date picked on the picker wins', () async {
      final r = await rig(phone: FakePhone(kandy));

      final answer = await r.service.ask(
        AssistantRequest(question: 'rain tomorrow', pickedDate: dayAfter),
      );

      expect(answer.text, contains('Forecast rain for $dayAfter'));
    });
  });

  group('when the farmer must be asked', () {
    test('an unreadable date, and a range one day cannot stand for', () async {
      for (final (question, notice) in [
        ('rain on the 5th', 'The day could not be read'),
        ('rain next week', 'More than one day was named'),
      ]) {
        final r = await rig(phone: FakePhone(kandy));

        final answer = await r.service.ask(
          AssistantRequest(question: question),
        );

        expect(answer.status, AssistantStatus.needsInput);
        expect(answer.missingSlot, 'date');
        expect(answer.notice, contains(notice));
        expect(answer.tasks, isEmpty);
        expect(r.http.forecastCalls, 0);
        await store.close();
        File(path).deleteSync();
      }
    });

    test('a past date and a date too far ahead say which', () async {
      final r = await rig(phone: FakePhone(kandy));

      final past = await r.service.ask(
        const AssistantRequest(question: 'rain yesterday'),
      );
      final far = await r.service.ask(
        const AssistantRequest(question: 'rain on 2099-01-01'),
      );

      expect(past.notice, contains('already passed'));
      expect(far.notice, contains('next 15 days'));
      expect(past.missingSlot, 'date');
      expect(far.missingSlot, 'date');
    });

    test('a location that was not allowed falls through to asking', () async {
      final plugin = DeniedLocationPlugin();
      final r = await rig(phone: GeolocatorPhoneLocation(plugin));

      final answer = await r.service.ask(
        const AssistantRequest(question: 'will it rain tomorrow'),
      );

      expect(plugin.requests, 1, reason: 'asked once, and refused');
      expect(answer.status, AssistantStatus.needsInput);
      expect(answer.missingSlot, 'location');
      expect(answer.notice, contains('Where is the field?'));
      expect(r.http.forecastCalls, 0);
    });

    test('a position outside Sri Lanka is not used', () async {
      final far = GeoLocation(latitude: 37.4, longitude: -122.1);
      final r = await rig(phone: FakePhone(far));

      final answer = await r.service.ask(
        const AssistantRequest(question: 'rain tomorrow'),
      );

      expect(answer.missingSlot, 'location');
      expect(answer.notice, contains('outside Sri Lanka'));
    });

    test('two districts', () async {
      final r = await rig(phone: FakePhone(kandy));

      final answer = await r.service.ask(
        const AssistantRequest(question: 'rain in Kandy or Galle tomorrow'),
      );

      expect(answer.missingSlot, 'location');
      expect(answer.notice, contains('More than one place'));
    });

    test('a question that matches no agent', () async {
      final r = await rig(phone: FakePhone(kandy));

      final answer = await r.service.ask(
        const AssistantRequest(question: 'hello there'),
      );

      expect(answer.status, AssistantStatus.needsInput);
      expect(answer.notice, contains('You can ask about: the weather; pests.'));
      expect(answer.tasks, isEmpty);
    });

    test('prompts are in the farmer\'s language', () async {
      final r = await rig(phone: FakePhone(null));

      for (final locale in ['en-LK', 'si-LK', 'ta-LK']) {
        final answer = await r.service.ask(
          AssistantRequest(question: 'rain tomorrow', locale: locale),
        );
        expect(answer.missingSlot, 'location', reason: locale);
        expect(answer.notice, isNotEmpty, reason: locale);
        if (locale != 'en-LK') {
          expect(answer.notice, isNot(contains('Where')), reason: locale);
        }
      }
    });
  });

  group('a photo of a pest', () {
    test('and a weather question are answered in one turn', () async {
      final r = await rig(phone: FakePhone(kandy));

      final answer = await r.service.ask(
        const AssistantRequest(
          question: 'what is this bug, and will it rain today',
          photoReference: 'file:///photos/1.jpg',
        ),
        onUpdate: (_) {},
      );

      expect(answer.status, AssistantStatus.answered, reason: _why(answer));
      expect(answer.tasks.map((t) => t.operation).toSet(), {
        'pest.identify',
        'weather.forecast',
      });
      expect(answer.tasks.every((t) => t.state == TaskState.succeeded), isTrue);
      final text = answer.text!;
      expect(text, contains('black cutworm'));
      expect(text, contains('Forecast rain for $today'));
      final pest = answer.tasks.firstWhere(
        (t) => t.operation == 'pest.identify',
      );
      expect(pest.label, 'Pest');
      expect(pest.findings, isNotEmpty);
      expect(r.errors, isEmpty);
    });

    test('alone, without any pest word in the question', () async {
      final r = await rig();

      final answer = await r.service.ask(
        const AssistantRequest(
          question: 'what is this?',
          photoReference: 'file:///photos/1.jpg',
        ),
      );

      expect(answer.status, AssistantStatus.answered, reason: _why(answer));
      expect(answer.tasks.single.operation, 'pest.identify');
      expect(r.http.forecastCalls, 0);
    });

    test('is reported as not ready when the model is missing', () async {
      final r = await rig(
        readiness: (d) async => d.operationId.value.startsWith('pest.')
            ? 'the pest model is not installed'
            : null,
        turnTimeout: const Duration(milliseconds: 400),
      );

      final answer = await r.service.ask(
        const AssistantRequest(
          question: 'what is this bug',
          photoReference: 'file:///photos/1.jpg',
        ),
      );

      expect(answer.status, AssistantStatus.timedOut, reason: _why(answer));
      expect(answer.text, isNull);
      expect(answer.tasks.single.state, TaskState.timedOut);
      expect(await store.unfinishedTurns(), isEmpty, reason: 'the turn ended');
    });
  });

  group('when the weather cannot be obtained', () {
    test('the farmer is told plainly, with the task shown as failed', () async {
      final r = await rig(
        http: FakeWeatherHttp(down: true),
        phone: FakePhone(kandy),
      );

      final answer = await r.service.ask(
        const AssistantRequest(question: 'rain tomorrow'),
      );

      expect(answer.status, AssistantStatus.abstained);
      expect(answer.text, isNull);
      expect(answer.notice, 'Some information could not be obtained.');
      expect(answer.tasks.single.state, TaskState.failed);
      expect(r.http.forecastCalls, 2, reason: 'two attempts');
    });
  });

  group('progress', () {
    test('is reported as the task list changes', () async {
      final r = await rig(phone: FakePhone(kandy));
      final updates = <List<AssistantTask>>[];

      await r.service.ask(
        const AssistantRequest(question: 'rain today'),
        onUpdate: updates.add,
      );

      expect(updates, isNotEmpty);
      expect(updates.last.single.state, TaskState.succeeded);
    });
  });
}

// ---------------------------------------------------------------------------

class _Rig {
  _Rig(this.service, this.http, this.errors);

  final AssistantTurnService service;
  final FakeWeatherHttp http;
  final List<Object> errors;
}

String _why(AssistantAnswer a) =>
    '${a.status} notice=${a.notice} detail=${a.detail} tasks=${[for (final t in a.tasks) '${t.operation}:${t.state.name}:${t.summary}']}';

class _Replying implements SlmInference {
  _Replying(this.reply);

  final String Function(SlmRequest request) reply;

  @override
  Future<SlmResult> infer(SlmRequest request) async => SlmSuccess(
    reply(request),
    const SlmMetrics(elapsed: Duration.zero, queue: Duration.zero),
  );
}

final _soilSource = SoilSource(
  sourceId: 'soil-guide',
  title: 'Soil management',
  publisher: 'Department of Agriculture, Sri Lanka',
  url: 'https://example.org/soil',
  snapshotDate: DateTime.utc(2026, 2, 3),
  sha256: 'f' * 64,
);

PackInfo _packInfo(String id) => PackInfo(
  packId: id,
  packVersion: '2026.12.1',
  kbVersion: 'kb-1',
  reviewStatus: ReviewStatus.unreviewed,
);

class _SoilGuide implements SoilKnowledge {
  @override
  Future<PackInfo> packInfo() async => _packInfo('soil-knowledge');

  @override
  Future<List<SoilPassage>> search(String query, {required int limit}) async =>
      [
        SoilPassage(
          passageId: 1,
          heading: 'Soil > Organic matter',
          body: 'Adding compost improves soil structure.',
          sha256: '1' * 64,
          source: _soilSource,
        ),
      ];

  @override
  Future<List<SoilCrop>> resolveCrop(String name) async => const [];

  @override
  Future<List<SoilCropName>> cropNames() async => const [];

  @override
  Future<List<FertilizerSchedule>> schedules(String cropId) async => const [];

  @override
  Future<List<LimeRate>> limeRates() async => const [];
}

class _SoilMap implements SoilMap {
  @override
  Future<PackInfo> packInfo() async => _packInfo('soil-map');

  @override
  Future<SoilCell?> cellAt(GeoLocation location) async => SoilCell(
    cellId: 1,
    zone: null,
    values: const {
      SoilProperty.ph: [480, 495, 500, 510, 520],
    },
    source: _soilSource,
    zoneSource: _soilSource,
  );
}

/// An agent only this test knows. Its runner fails, which is enough to show
/// that its operation was planned and dispatched.
AgentRegistration _waterRegistration({
  List<InputPortSpec> also = const [],
  void Function(TaskInvocation request)? onRun,
}) {
  const operation = OperationId('water.plan');
  final roster = AgentRoster(
    displayName: 'Water',
    description: 'When to water',
    keywords: ['irrigate'],
  );
  return AgentRegistration(
    specs: [
      OperationSpec(
        id: operation,
        summary: 'Say when to water a crop.',
        inputs: [
          const InputPortSpec(
            name: 'question',
            type: questionValueType,
            required: true,
          ),
          ...also,
        ],
        outputType: const ValueType('WaterFinding'),
        contractVersion: 1,
        plannerLabel: const PlannerLabel(
          name: 'water',
          description: 'when to water a crop',
        ),
      ),
    ],
    descriptors: [
      ImplementationDescriptor(
        implementationId: 'water.plan.local',
        operationId: operation,
        site: ExecutionSite.local,
        contractVersion: 1,
        implementationVersion: '1',
        supportedLocales: const {'en-LK'},
        privacyClasses: const {'public'},
      ),
    ],
    estimate: soilEstimate,
    runner: _FailingRunner(onRun),
    roster: {for (final language in rosterLanguages) language: roster},
  );
}

class _FailingRunner implements TaskRunner {
  _FailingRunner(this.onRun);
  final void Function(TaskInvocation request)? onRun;

  @override
  Future<TaskOutcome> run(TaskInvocation request) {
    onRun?.call(request);
    throw StateError('no water data');
  }
}
