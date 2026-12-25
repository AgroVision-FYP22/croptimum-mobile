import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Sends the production Planner request to a llama.cpp server
/// (`llama-server --jinja`). The Planner still builds the prompt, grammar and
/// token limit; only the runtime differs from the phone.
final class HttpSlmInference implements SlmInference {
  HttpSlmInference({
    required this.endpoint,
    this.adapterScale,
    this.adapterId = 0,
  });

  final Uri endpoint;

  /// How strongly the server applies its LoRA adapter, so that one server can
  /// serve roles with and without it. Null keeps the server's own setting.
  final double? adapterScale;

  /// Which of the server's `--lora` files [adapterScale] applies to, in the
  /// order they were given. The server leaves the others out.
  final int adapterId;

  String? lastOutput;
  String? lastFinishReason;
  String? lastError;

  /// Greedy, like the phone's native sampler. Qwen3 opens with a reasoning
  /// block unless its template disables it, which the grammar cannot allow.
  final Map<String, Object?> settings = const {
    'temperature': 0,
    'top_k': 1,
    'seed': 1,
    'cache_prompt': false,
    'chat_template_kwargs': {'enable_thinking': false},
  };

  /// Identifies the server build and the context it really allocated.
  Future<Map<String, Object?>> properties() async {
    final response = await _send('GET', '/props', null);
    final body = jsonDecode(response.body) as Map<String, Object?>;
    final generation = body['default_generation_settings'];
    return {
      'build': body['build_info'],
      'contextTokens': generation is Map ? generation['n_ctx'] : null,
    };
  }

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    lastOutput = lastFinishReason = lastError = null;
    final watch = Stopwatch()..start();
    SlmMetrics metrics([Map<String, Object?>? usage]) => SlmMetrics(
      elapsed: watch.elapsed,
      queue: Duration.zero,
      promptTokens: usage?['prompt_tokens'] as int?,
      outputTokens: usage?['completion_tokens'] as int?,
    );
    final ({int status, String body}) response;
    try {
      response = await _send('POST', '/v1/chat/completions', {
        'messages': [
          {'role': 'system', 'content': request.instructions},
          for (final example in request.examples) ...[
            {'role': 'user', 'content': example.input},
            {'role': 'assistant', 'content': example.output},
          ],
          {'role': 'user', 'content': request.input},
        ],
        'max_tokens': request.maxOutputTokens,
        'grammar': ?request.outputGrammar,
        if (adapterScale case final scale?)
          'lora': [
            {'id': adapterId, 'scale': scale},
          ],
        ...settings,
      }).timeout(request.timeout ?? const Duration(minutes: 5));
    } on TimeoutException {
      return SlmFailure(SlmFailureReason.timedOut, metrics());
    }
    if (response.status != HttpStatus.ok) {
      lastError = response.body;
      return SlmFailure(SlmFailureReason.runtimeFailure, metrics());
    }
    final body = jsonDecode(response.body) as Map<String, Object?>;
    final choice = (body['choices'] as List).first as Map<String, Object?>;
    final message = choice['message'] as Map<String, Object?>;
    lastFinishReason = choice['finish_reason'] as String?;
    final output = lastOutput = message['content'] as String? ?? '';
    return SlmSuccess(output, metrics(body['usage'] as Map<String, Object?>?));
  }

  /// A lost server ends the run. Counting it as a Planner failure would make a
  /// crash look like a bad model.
  Future<({int status, String body})> _send(
    String method,
    String path,
    Object? json,
  ) async {
    final client = HttpClient();
    try {
      final request = await client.openUrl(method, endpoint.resolve(path));
      if (json != null) {
        // A fixed length, because some servers reject chunked bodies.
        final payload = utf8.encode(jsonEncode(json));
        request.headers.contentType = ContentType.json;
        request.contentLength = payload.length;
        request.add(payload);
      }
      final response = await request.close();
      return (
        status: response.statusCode,
        body: await utf8.decodeStream(response),
      );
    } finally {
      client.close(force: true);
    }
  }
}
