import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Largest reply the bridge reads. A result holds at most 32 short findings.
const int maxReplyBytes = 2 * 1024 * 1024;

/// What the bridge needs from an HTTP reply.
class HttpReply {
  HttpReply({
    required this.statusCode,
    required this.body,
    Map<String, String> headers = const {},
  }) : headers = Map.unmodifiable(headers);

  final int statusCode;
  final List<int> body;

  /// Header names in lower case.
  final Map<String, String> headers;
}

/// One HTTP exchange. The bridge takes this as a parameter so that tests need
/// no server.
///
/// It must not follow redirects, which could send the bearer token elsewhere.
/// Throws [TimeoutException] when [timeout] passes, [HttpCancelled] when
/// [cancel] completes, [ReplyTooLarge] past [maxReplyBytes] and an
/// [IOException] when the connection fails.
typedef HttpSend = Future<HttpReply> Function(
  String method,
  Uri uri, {
  required Map<String, String> headers,
  required List<int> body,
  required Duration timeout,
  Future<void>? cancel,
});

/// The caller no longer wants the reply.
class HttpCancelled implements Exception {
  const HttpCancelled();
}

/// The reply was longer than [maxReplyBytes].
class ReplyTooLarge implements Exception {
  const ReplyTooLarge();
}

/// The default [HttpSend], built on `dart:io`.
class DartIoHttpTransport {
  DartIoHttpTransport({HttpClient? client}) : _client = client ?? HttpClient();

  final HttpClient _client;

  Future<HttpReply> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    required List<int> body,
    required Duration timeout,
    Future<void>? cancel,
  }) {
    final done = Completer<HttpReply>();
    HttpClientRequest? request;
    StreamSubscription<List<int>>? reading;

    // One limit for the whole exchange, so that a reply that trickles in
    // cannot outlive the task.
    void stop(Object error) {
      if (done.isCompleted) return;
      done.completeError(error);
      request?.abort();
      unawaited(reading?.cancel());
    }

    Future<void> exchange() async {
      final opened = request = await _client.openUrl(method, uri);
      if (done.isCompleted) {
        opened.abort();
        return;
      }
      opened.followRedirects = false;
      headers.forEach(opened.headers.set);
      opened.contentLength = body.length;
      opened.add(body);
      final response = await opened.close();
      if (done.isCompleted) {
        await response.listen(null).cancel();
        return;
      }
      final bytes = BytesBuilder(copy: false);
      reading = response.listen(
        (chunk) {
          if (bytes.length + chunk.length > maxReplyBytes) {
            stop(const ReplyTooLarge());
          } else {
            bytes.add(chunk);
          }
        },
        onError: (Object error) => stop(error),
        onDone: () {
          if (done.isCompleted) return;
          final received = <String, String>{};
          response.headers.forEach(
            (name, values) => received[name] = values.join(','),
          );
          done.complete(
            HttpReply(
              statusCode: response.statusCode,
              body: bytes.takeBytes(),
              headers: received,
            ),
          );
        },
        cancelOnError: true,
      );
    }

    final timer = Timer(
      timeout,
      () => stop(TimeoutException('The request timed out.')),
    );
    cancel?.then((_) => stop(const HttpCancelled()));
    unawaited(exchange().catchError((Object error) => stop(error)));
    return done.future.whenComplete(timer.cancel);
  }

  void close() => _client.close(force: true);
}
