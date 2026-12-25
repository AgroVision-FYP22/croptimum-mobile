import 'dart:math';

/// What the link did in one band of upload speed.
typedef LinkBand = ({
  double drops,
  double seconds,
  double questions,
  double startedOffline,
});

const _emptyBand = (
  drops: 0.0,
  seconds: 0.0,
  questions: 0.0,
  startedOffline: 0.0,
);

/// How often the link was lost in earlier questions, for three bands of upload
/// speed. It holds counts only, nothing about a question.
final class LinkHistory {
  LinkHistory([List<LinkBand>? bands])
    : _bands = bands == null
          ? List.filled(bandCount, _emptyBand)
          : List.of(bands) {
    if (_bands.length != bandCount) {
      throw ArgumentError('There are $bandCount bands.');
    }
  }

  /// Reads what [toJson] wrote. Throws [FormatException] on anything else.
  factory LinkHistory.fromJson(Object? json) {
    if (json is! List || json.length != bandCount) {
      throw const FormatException('Not a link history');
    }
    return LinkHistory([
      for (final band in json)
        if (band is List &&
            band.length == 4 &&
            band.every((n) => n is num && n.isFinite && n >= 0))
          (
            drops: (band[0] as num).toDouble(),
            seconds: (band[1] as num).toDouble(),
            questions: (band[2] as num).toDouble(),
            startedOffline: (band[3] as num).toDouble(),
          )
        else
          throw const FormatException('Not a link history'),
    ]);
  }

  static const bandCount = 3;

  final List<LinkBand> _bands;

  /// The band of an upload speed in Mbit/s.
  LinkBand at(double mbps) => _bands[_index(mbps)];

  /// Adds one finished question. [drops] does not count starting offline.
  /// [seconds] is how long the link was watched, 0 when the phone did not
  /// manage the question.
  void add({
    required double mbps,
    required int drops,
    required double seconds,
    required bool startedOffline,
  }) {
    final band = at(mbps);
    _bands[_index(mbps)] = (
      drops: band.drops + (seconds > 0 ? max(0, drops) : 0),
      seconds: band.seconds + max(0, seconds),
      questions: band.questions + 1,
      startedOffline: band.startedOffline + (startedOffline ? 1 : 0),
    );
  }

  List<Object?> toJson() => [
    for (final b in _bands) [b.drops, b.seconds, b.questions, b.startedOffline],
  ];

  static int _index(double mbps) => mbps < 0.55
      ? 0
      : mbps < 1.1
      ? 1
      : 2;
}
