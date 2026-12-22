// Runs the English questions of the separate croptimum-eval-kit through the
// app's whole turn on this computer, with the real soil packs and the live
// weather service, and writes every answer to a file for review.
//
//   flutter test evaluation/kit_answers_test.dart \
//     --dart-define=KIT=<croptimum_eval_v1.jsonl> \
//     --dart-define=ROOT=<folder holding packs/soil and packs/soil_map> \
//     --dart-define=OUT=<answers.jsonl> \
//     [--dart-define=MODEL=http://127.0.0.1:8080] \
//     [--dart-define=PROFILE=true]
//
// The Planner's topic is taken from the dataset, so a planning mistake cannot
// hide what a worker does. Without MODEL, the checked template answer is kept.
// With it, the model rewrites and judges that answer, as on the phone.
// PROFILE supplies the farmer's crop and district as a saved field, which the
// app cannot do yet.
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/soil_packs.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/sri_lanka_places.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../evaluation/slm/planner_eval/http_slm_inference.dart';

const _kit = String.fromEnvironment('KIT');
const _root = String.fromEnvironment('ROOT');
const _out = String.fromEnvironment('OUT');
const _model = String.fromEnvironment('MODEL');
const _profile = bool.fromEnvironment('PROFILE');

void main() {
  test('answer the kit', () async {
    final opened = await openSoilPacks(_root);
    expect(opened.outcome, SoilPacksOutcome.opened, reason: opened.reason);
    final registrations = defaultRegistrations(
      weather: WeatherForecastWorker(
        forecastSource: OpenMeteoForecastSource(get: DartIoHttpClient().get),
      ),
      // Offered as in the app. The kit has no photos, so it is never reached.
      pest: PestAgent(const _NoVision(), const _NoKnowledge()),
      soilKnowledge: opened.packs!.knowledge,
      soilMap: opened.packs!.map,
    );
    final folder = Directory.systemTemp.createTempSync('kit_answers');
    final lines = <String>[];
    for (final line in File(_kit).readAsLinesSync()) {
      final item = jsonDecode(line) as Map<String, Object?>;
      final question = item['question'] as Map<String, Object?>;
      if (question['script'] != 'english' || item['base_id'] != null) continue;
      final expected = item['expected'] as Map<String, Object?>;
      final route =
          (expected['route'] as List?)?.cast<String>() ??
          [(item['unit'] as Map)['agent'] as String];
      final inference = _Scripted(
        route.first.split('_').first,
        _model.isEmpty ? null : HttpSlmInference(endpoint: Uri.parse(_model)),
      );
      final context = item['context'] as Map?;
      final district = context?['district'] as String?;
      final crop = context?['crop'] as String?;
      final service = AssistantTurnService(
        registrations: registrations,
        store: await openWorkflowStore(
          path: '${folder.path}/${item['id']}.db',
          registrations: registrations,
        ),
        inputBuilder: TurnInputBuilder(
          dates: TurnDateReader(),
          locations: TurnLocationResolver(phone: _PhoneIn(district)),
          profiles: _profile ? _Field(crop) : null,
          soil: opened.packs!.knowledge,
        ),
        inference: inference,
      );
      final watch = Stopwatch()..start();
      final answer = await service.ask(
        AssistantRequest(question: question['text'] as String),
      );
      lines.add(
        jsonEncode({
          'id': item['id'],
          'route': route,
          'behaviour': expected['behaviour'],
          'question': question['text'],
          'district': district,
          'crop': crop,
          'status': answer.status.name,
          'planner': answer.planSource?.name,
          'answer': answer.text,
          'notice': answer.notice,
          'detail': answer.detail,
          'read': {
            for (final entry in answer.inputs.readings.entries)
              entry.key: {
                'value': switch (entry.value.value) {
                  final FieldArea area => area.toCanonical(),
                  final FertilizerConditions facts => facts.toCanonical(),
                  final SoilTestValues test => test.toCanonical(),
                  final other => other,
                },
                'spans': [for (final span in entry.value.spans) span.text],
                'notes': [for (final note in entry.value.notes) note.name],
              },
          },
          'tasks': [
            for (final task in answer.tasks)
              {
                'operation': task.operation,
                'state': task.state.name,
                'summary': task.summary,
                'findings': task.findings,
              },
          ],
          'checked': inference.checked,
          'draft': inference.draft,
          'verdict': inference.verdict,
          'ms': watch.elapsedMilliseconds,
        }),
      );
    }
    File(_out).writeAsStringSync('${lines.join('\n')}\n');
    folder.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 20)));
}

/// Plans from the dataset's route. Without a [model], returns the checked
/// findings unchanged and passes them.
final class _Scripted implements SlmInference {
  _Scripted(this.topic, this.model);

  final String topic;
  final SlmInference? model;
  String? checked;
  String? draft;
  String? verdict;

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    const metrics = SlmMetrics(elapsed: Duration.zero, queue: Duration.zero);
    if (request.role == SlmRole.planner) {
      final known = plannerTopics.any((t) => t.name == topic);
      return SlmSuccess(known ? topic : 'other', metrics);
    }
    final isDraft = request.role == SlmRole.synthesizer;
    if (isDraft) {
      checked = (jsonDecode(request.input) as Map)['checkedFindings'] as String;
    }
    final result =
        await model?.infer(request) ??
        SlmSuccess(isDraft ? checked! : 'PASS', metrics);
    final text = result is SlmSuccess ? result.output : '$result';
    isDraft ? draft = text : verdict = text;
    return result;
  }
}

/// A phone standing in the capital of the farmer's district.
final class _PhoneIn implements PhoneLocationSource {
  const _PhoneIn(this.district);

  final String? district;

  @override
  Future<PhoneFix?> lastKnown() async {
    final name = district?.toLowerCase();
    for (final place in sriLankaDistrictPlaces) {
      if (name != null && place.english.contains(name)) {
        return PhoneFix(location: place.location, takenAt: DateTime.now());
      }
    }
    return null;
  }
}

/// The farmer's saved field.
final class _Field implements FieldProfileSource {
  const _Field(this.crop);

  final String? crop;

  @override
  Future<FieldProfile?> current() async => FieldProfile(crop: crop);
}

final class _NoVision implements PestVision {
  const _NoVision();

  @override
  Future<PestVisionResult> classify(PestPhoto photo) =>
      throw StateError('the kit has no photos');
}

final class _NoKnowledge implements PestKnowledge {
  const _NoKnowledge();

  @override
  Future<PestEvidence?> byClass(int classId, String question) =>
      throw StateError('the kit has no photos');

  @override
  Future<PestNamedEvidence> byName(String name, String question) =>
      throw StateError('the kit has no pest names');
}
