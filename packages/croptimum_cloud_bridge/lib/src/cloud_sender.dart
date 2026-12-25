import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'access_token_source.dart';
import 'auth_client.dart';
import 'http_transport.dart';
import 'task_failure.dart';

/// Most HTTP requests one [CloudSender.send] makes.
const _maxRequests = 3;

/// How much longer than the deadline a reply is awaited, so that the server's
/// own timeout answer arrives.
const cloudReplyGrace = Duration(seconds: 1);

/// A server clock difference that can explain an early timeout.
const _clockTolerance = Duration(seconds: 5);

/// Time that must remain for a resend with a corrected deadline to be useful.
const _minResendTime = Duration(seconds: 2);

/// A request body, written for the deadline it is given.
typedef CloudBody = ({String contentType, Uint8List bytes}) Function(
  DateTime deadlineAt,
);

/// The sending rules every edge request follows: sign-in with one refresh, one
/// resend of the same bytes after a dropped connection, a deadline corrected
/// for the server's clock, cancellation, and one meaning for each status.
///
/// The gateway replays its answer for a repeated request id, so resending is
/// safe.
class CloudSender {
  CloudSender({
    required this._transport,
    required this._tokens,
    this._onConsentRequired,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final HttpSend _transport;
  final AccessTokenSource _tokens;
  final void Function()? _onConsentRequired;
  final DateTime Function() _clock;

  /// Server time minus phone time, from the latest reply. The server compares
  /// the deadline with its own clock, and a phone's can be hours out.
  Duration _serverOffset = Duration.zero;

  /// Posts to [endpoint] what [prepare] writes and returns what [read] makes of
  /// the reply. [codeOf] gives the error a readable reply carries, if any.
  ///
  /// Every problem is thrown as a [CloudFailure].
  Future<T> send<T>({
    required Uri endpoint,
    required DateTime deadline,
    required Future<void> cancellation,
    required Future<CloudBody> Function() prepare,
    required T Function(List<int> body) read,
    required TaskFailureCode? Function(T reply) codeOf,
  }) async {
    var cancelled = false;
    final stop = cancellation.then<void>((_) {
      cancelled = true;
    });
    Duration remaining() => deadline.difference(_clock().toUtc());

    // Waits for [work], but not past the deadline or a cancellation.
    Future<R> guard<R>(Future<R> Function() work) async {
      await null; // lets an already completed cancellation be seen
      if (cancelled) throw _cancelled;
      final left = remaining();
      if (left <= Duration.zero) throw _timedOut;
      return Future.any([work(), stop.then<R>((_) => throw _cancelled)])
          .timeout(left + cloudReplyGrace, onTimeout: () => throw _timedOut);
    }

    try {
      final body = await guard(prepare);
      var token = await _token(guard, _tokens.accessToken);

      var requests = 0;
      var resentAfterDrop = false;
      var refreshed = false;
      var resentForClock = false;
      var offset = _serverOffset;
      var encoded = body(deadline.add(offset));
      while (true) {
        final HttpReply reply;
        try {
          reply = await guard(() {
            requests++;
            return _transport(
              'POST',
              endpoint,
              headers: {
                'accept': 'application/json',
                'authorization': 'Bearer $token',
                'content-type': encoded.contentType,
              },
              body: encoded.bytes,
              timeout: remaining() + cloudReplyGrace,
              cancel: cancellation,
            );
          });
        } on TimeoutException {
          throw _timedOut;
        } on ReplyTooLarge {
          throw const CloudFailure(
            TaskFailureCode.badResult,
            'The reply is too large.',
          );
        } on IOException {
          // The same bytes and request id: if the server already did the work,
          // it sends the same answer again.
          if (!resentAfterDrop &&
              requests < _maxRequests &&
              remaining() > Duration.zero) {
            resentAfterDrop = true;
            continue;
          }
          throw const CloudFailure(
            TaskFailureCode.network,
            'The connection failed.',
          );
        }
        _learnOffset(reply);

        if (reply.statusCode == 401) {
          if (refreshed || requests >= _maxRequests) throw _signInNeeded;
          refreshed = true;
          final rejected = token;
          token = await _token(
            guard,
            () => _tokens.refreshAfterRejection(rejected),
          );
          continue;
        }
        if (reply.statusCode == 403 && _isConsentRequired(reply.body)) {
          _onConsentRequired?.call();
        }
        if (reply.statusCode != 200) throw _httpFailure(reply);

        final answer = read(reply.body);
        // An early timeout from a server whose clock differs from the one the
        // deadline was written for.
        if (!resentForClock &&
            requests < _maxRequests &&
            codeOf(answer) == TaskFailureCode.timeout &&
            remaining() >= _minResendTime &&
            (_serverOffset - offset).abs() > _clockTolerance) {
          resentForClock = true;
          offset = _serverOffset;
          encoded = body(deadline.add(offset));
          continue;
        }
        return answer;
      }
    } on CloudFailure catch (failure) {
      throw cancelled ? _cancelled : failure;
    } catch (_) {
      // The cause is not kept: its message could hold what was sent.
      throw cancelled
          ? _cancelled
          : const CloudFailure(
              TaskFailureCode.interrupted,
              'The cloud request stopped unexpectedly.',
            );
    }
  }

  Future<String> _token(
    Future<R> Function<R>(Future<R> Function() work) guard,
    Future<String?> Function() read,
  ) async {
    final String? token;
    try {
      token = await guard(read);
    } on CloudFailure {
      rethrow;
    } on AuthFailure catch (failure) {
      // Signed in, but no token could be had just now.
      throw switch (failure.error) {
        AuthError.offline => const CloudFailure(
          TaskFailureCode.network,
          'The connection failed.',
        ),
        AuthError.unavailable => const CloudFailure(
          TaskFailureCode.unavailable,
          'The server is unavailable.',
        ),
        _ => _signInNeeded,
      };
    } catch (_) {
      throw _signInNeeded;
    }
    if (token == null || token.isEmpty) throw _signInNeeded;
    return token;
  }

  void _learnOffset(HttpReply reply) {
    final header = reply.headers['date'];
    if (header == null) return;
    try {
      // The header has whole seconds, so take the middle of that second.
      _serverOffset = HttpDate.parse(header)
          .add(const Duration(milliseconds: 500))
          .difference(_clock().toUtc());
    } on Exception {
      // A malformed date teaches nothing.
    }
  }

  static bool _isConsentRequired(List<int> body) {
    try {
      final json = jsonDecode(utf8.decode(body));
      return json is Map && json['code'] == 'consent_required';
    } on FormatException {
      return false;
    }
  }

  static CloudFailure _httpFailure(HttpReply reply) {
    final status = reply.statusCode;
    if (status == 429) {
      final seconds = int.tryParse(reply.headers['retry-after'] ?? '');
      return CloudFailure(
        TaskFailureCode.rateLimited,
        'Too many requests.',
        retryAfter: seconds == null || seconds < 0
            ? null
            : Duration(seconds: seconds),
      );
    }
    final (code, detail) = switch (status) {
      400 ||
      413 => (TaskFailureCode.invalidInput, 'The server refused the request.'),
      403 => (TaskFailureCode.denied, 'The server does not allow this.'),
      409 => (TaskFailureCode.conflict, 'The request id is already used.'),
      >= 500 && < 600 => (
        TaskFailureCode.unavailable,
        'The server is unavailable.',
      ),
      _ => (TaskFailureCode.badResult, 'Unexpected server status.'),
    };
    return CloudFailure(code, detail);
  }

  static const _cancelled = CloudFailure(
    TaskFailureCode.cancelled,
    'Cancelled.',
  );
  static const _timedOut = CloudFailure(
    TaskFailureCode.timeout,
    'The deadline passed.',
  );
  static const _signInNeeded = CloudFailure(
    TaskFailureCode.auth,
    'Sign in is needed.',
  );
}
