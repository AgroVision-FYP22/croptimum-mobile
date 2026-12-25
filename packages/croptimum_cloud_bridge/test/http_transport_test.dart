import 'dart:async';
import 'dart:io';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:test/test.dart';

/// The default transport against a server on this machine.
void main() {
  late HttpServer server;
  late DartIoHttpTransport transport;
  late Future<void> Function(HttpRequest) answer;
  final paths = <String>[];

  setUp(() async {
    paths.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      paths.add(request.uri.path);
      await answer(request);
    });
    transport = DartIoHttpTransport();
  });

  tearDown(() async {
    transport.close();
    await server.close(force: true);
  });

  Future<HttpReply> send({
    Duration timeout = const Duration(seconds: 5),
    Future<void>? cancel,
  }) => transport.send(
    'POST',
    Uri.parse('http://127.0.0.1:${server.port}/edge/tasks'),
    headers: {'authorization': 'Bearer test-token'},
    body: [1, 2, 3],
    timeout: timeout,
    cancel: cancel,
  );

  test('sends the bytes and reads the reply', () async {
    answer = (request) async {
      final body = await request.expand((c) => c).toList();
      expect(body, [1, 2, 3]);
      expect(request.headers.value('authorization'), 'Bearer test-token');
      request.response.headers.date = DateTime.utc(2026, 12, 25);
      request.response.write('hello');
      await request.response.close();
    };
    final reply = await send();
    expect(reply.statusCode, 200);
    expect(String.fromCharCodes(reply.body), 'hello');
    expect(reply.headers['date'], 'Fri, 25 Dec 2026 00:00:00 GMT');
  });

  test('does not follow a redirect', () async {
    answer = (request) async {
      request.response.statusCode = 303;
      request.response.headers.set('location', '/elsewhere');
      await request.response.close();
    };
    expect((await send()).statusCode, 303);
    expect(paths, ['/edge/tasks']);
  });

  test('refuses a reply over the limit', () async {
    answer = (request) async {
      request.response.add(List.filled(maxReplyBytes + 1, 0));
      try {
        await request.response.close();
      } on Exception {
        // The client hung up.
      }
    };
    await expectLater(send(), throwsA(isA<ReplyTooLarge>()));
  });

  test('times out, also while the reply is arriving', () async {
    answer = (request) async {};
    await expectLater(
      send(timeout: const Duration(milliseconds: 100)),
      throwsA(isA<TimeoutException>()),
    );
    answer = (request) async {
      request.response.bufferOutput = false;
      request.response.write('part');
    };
    await expectLater(
      send(timeout: const Duration(milliseconds: 200)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('stops when cancelled', () async {
    final cancel = Completer<void>();
    answer = (request) async => cancel.complete();
    await expectLater(
      send(cancel: cancel.future),
      throwsA(isA<HttpCancelled>()),
    );
  });
}
