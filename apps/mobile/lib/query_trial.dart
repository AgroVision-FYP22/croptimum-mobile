import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_device_runtime/croptimum_device_runtime.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'app/android_resource_source.dart';
import 'app/assistant_composition.dart';
import 'app/assistant_turn.dart';
import 'app/turn_inputs/turn_location.dart';

/// Development only: answers recorded queries with the app's own assistant and
/// writes what every step did. The photo picker, the phone's position, the
/// weather service and the day are replaced by recorded values.
///
/// Reads `trial/input.json` in the app's documents folder:
/// `{"now": "ISO time", "queries": [{"id", "message", "crop", "photo",
/// "weather": {"YYYY-MM-DD": [rainMm, minC, maxC]}}]}`, with photos beside it.
/// Appends one line per query to `trial/results.jsonl`, and skips queries
/// already there. `evaluation/query_trial.py` prepares and collects the files.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text('Query trial')),
    ),
  );
  unawaited(
    _run().then(
      (_) => debugPrint('QueryTrial complete'),
      onError: (Object error) => debugPrint('QueryTrial failed: $error'),
    ),
  );
}

Future<void> _run() async {
  final documents = await getApplicationDocumentsDirectory();
  final folder = '${documents.path}/trial';
  final input = jsonDecode(
    await File('$folder/input.json').readAsString(),
  ) as Map<String, Object?>;
  final results = File('$folder/results.jsonl');
  final done = {
    if (results.existsSync())
      for (final line in results.readAsLinesSync())
        (jsonDecode(line) as Map<String, Object?>)['id'],
  };

  // The clock runs on from the recorded time.
  final start = DateTime.parse(input['now']! as String);
  final running = Stopwatch()..start();
  DateTime clock() => start.add(running.elapsed);

  final weather = _RecordedWeather();
  final calls = <Map<String, Object?>>[];
  final service = await createAssistantService(
    monitor: DeviceResourceMonitor(const AndroidResourceSource()),
    httpGet: weather.get,
    phone: const _NoPosition(),
    readPhoto: (reference) => File('$folder/$reference').readAsBytes(),
    observeBackend: (backend) => _RecordingBackend(backend, calls),
    clock: clock,
  );
  service.setChatOpen(true);

  for (final query
      in (input['queries']! as List<Object?>).cast<Map<String, Object?>>()) {
    if (done.contains(query['id'])) continue;
    calls.clear();
    weather
      ..days = query['weather'] as Map<String, Object?>?
      ..requests.clear();
    final watch = Stopwatch()..start();
    Map<String, Object?> record;
    try {
      final answer = await service.ask(
        AssistantRequest(
          question: query['message']! as String,
          photoReference: query['photo'] as String?,
          pickedCrop: query['crop'] as String?,
        ),
      );
      record = {
        'status': answer.status.name,
        'planSource': answer.planSource?.name,
        'answer': answer.text,
        'notice': answer.notice,
        'missing': answer.missingSlot,
        'detail': answer.detail,
        'inputs': answer.inputs.values.keys.toList(),
        'tasks': [
          for (final task in answer.tasks)
            {
              'operation': task.operation,
              'state': task.state.name,
              'summary': task.summary,
              'findings': task.findings,
            },
        ],
      };
    } on Object catch (error) {
      record = {'status': 'error', 'detail': '$error'};
    }
    await results.writeAsString(
      '${jsonEncode({'id': query['id'], 'message': query['message'], 'elapsedMs': watch.elapsedMilliseconds, ...record, 'modelCalls': calls, 'weatherRequests': weather.requests})}\n',
      mode: FileMode.append,
      flush: true,
    );
    debugPrint('QueryTrial ${query['id']} ${record['status']}');
  }
}

/// The recorded days in the shape of an Open-Meteo reply.
final class _RecordedWeather {
  Map<String, Object?>? days;
  final requests = <String>[];

  Future<HttpResponseData> get(Uri uri, {required Duration timeout}) async {
    final date = uri.queryParameters['start_date']!;
    final latitude = uri.queryParameters['latitude']!;
    final longitude = uri.queryParameters['longitude']!;
    requests.add('$latitude,$longitude $date');
    final day = days?[date] as List<Object?>?;
    if (day == null) return HttpResponseData(statusCode: 404, body: const []);
    return HttpResponseData(
      statusCode: 200,
      body: utf8.encode(
        jsonEncode({
          'latitude': double.parse(latitude),
          'longitude': double.parse(longitude),
          'utc_offset_seconds': 19800,
          'daily_units': {
            'time': 'iso8601',
            'precipitation_sum': 'mm',
            'temperature_2m_max': '°C',
            'temperature_2m_min': '°C',
          },
          'daily': {
            'time': [date],
            'precipitation_sum': [day[0]],
            'temperature_2m_min': [day[1]],
            'temperature_2m_max': [day[2]],
          },
        }),
      ),
    );
  }
}

/// Every recorded query names its place.
final class _NoPosition implements PhoneLocationSource {
  const _NoPosition();

  @override
  Future<PhoneFix?> lastKnown() async => null;
}

/// Records what each role was given and wrote. It changes nothing.
final class _RecordingBackend implements SlmBackend {
  _RecordingBackend(this._inner, this._calls);

  final SlmBackend _inner;
  final List<Map<String, Object?>> _calls;

  @override
  int get contextTokens => _inner.contextTokens;

  @override
  Future<void> load(SlmCancellation cancellation) => _inner.load(cancellation);

  @override
  Future<SlmPreparedPrompt> prepare(
    SlmRequest request,
    SlmCancellation cancellation,
  ) => _inner.prepare(request, cancellation);

  @override
  Future<SlmGeneration> generate(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
  ) async {
    final watch = Stopwatch()..start();
    final call = <String, Object?>{
      'role': request.role.name,
      'input': request.input,
      'promptTokens': prompt.tokenIds.length,
    };
    _calls.add(call);
    try {
      final result = await _inner.generate(request, prompt, cancellation);
      call.addAll({
        'output': result.output,
        'outputTokens': result.outputTokens,
        'cachePath': result.checkpointPath,
        'reusedTokens': result.reusedPromptTokens,
      });
      return result;
    } on Object catch (error) {
      call['error'] = '${error.runtimeType}';
      rethrow;
    } finally {
      call['elapsedMs'] = watch.elapsedMilliseconds;
    }
  }

  @override
  Future<void> resetSequence() => _inner.resetSequence();

  @override
  Future<void> unload() => _inner.unload();
}
