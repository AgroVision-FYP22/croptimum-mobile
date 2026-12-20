import 'dart:async';
import 'dart:io';

import 'constants.dart';

/// What the weather source needs from an HTTP response.
class HttpResponseData {
  HttpResponseData({
    required this.statusCode,
    required List<int> body,
    Map<String, String> headers = const {},
  }) : body = List.unmodifiable(body),
       headers = Map.unmodifiable(headers);

  final int statusCode;
  final List<int> body;

  /// Header names in lower case.
  final Map<String, String> headers;
}

/// One GET request. The weather source takes this as a parameter so that tests
/// never touch the network.
///
/// Throws [TimeoutException] when [timeout] passes, or an [IOException] when
/// the connection fails.
typedef HttpGet = Future<HttpResponseData> Function(
  Uri uri, {
  required Duration timeout,
});

/// The default [HttpGet], built on `dart:io`.
class DartIoHttpClient {
  DartIoHttpClient({HttpClient? client}) : _client = client ?? HttpClient();

  final HttpClient _client;

  Future<HttpResponseData> get(Uri uri, {required Duration timeout}) async {
    final request = await _client.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(timeout);
    final bytes = <int>[];
    await for (final chunk in response.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > maxWeatherResponseBytes) {
        throw const HttpException('Response is larger than the limit.');
      }
    }
    final headers = <String, String>{};
    response.headers.forEach(
      (name, values) => headers[name] = values.join(','),
    );
    return HttpResponseData(
      statusCode: response.statusCode,
      body: bytes,
      headers: headers,
    );
  }

  void close() => _client.close(force: true);
}
