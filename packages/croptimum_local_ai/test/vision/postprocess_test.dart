import 'dart:math' as math;

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/src/vision/postprocess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/manifests.dart';

OutputSpec spec([Map<String, Object?> output = const {}]) =>
    VisionManifest.fromJson(manifestJson(output: output)).output;

final _corrupt = throwsA(
  isA<PortException>().having((e) => e.code, 'code', PortErrorCode.corrupt),
);

void main() {
  // Index 0 is the highest value but belongs to no scored label.
  const raw = [127.0, 10.0, 80.0, 20.0, -128.0];

  test('dequantises and takes the softmax over the scored labels only', () {
    final scores = scoreLabels(raw, spec(), {1: 'low', 3: 'high'});

    // Logits (20 - 10) * 0.5 = 5 and (10 - 10) * 0.5 = 0.
    final high = math.exp(5) / (math.exp(5) + 1);
    expect([for (final s in scores) s.visualLabel], ['high', 'low']);
    expect(scores.first.score, closeTo(high, 1e-9));
    expect(scores.last.score, closeTo(1 - high, 1e-9));
  });

  test('gives scores that sum to one, highest first', () {
    final scores = scoreLabels(raw, spec(), {1: 'a', 2: 'b', 3: 'c', 4: 'd'});

    expect([for (final s in scores) s.visualLabel], ['b', 'c', 'a', 'd']);
    expect(scores.fold(0.0, (sum, s) => sum + s.score), closeTo(1, 1e-6));
  });

  test('keeps output order between equal values', () {
    final scores = scoreLabels([0, 3, 3], spec(), {2: 'later', 1: 'first'});

    expect([for (final s in scores) s.visualLabel], ['first', 'later']);
  });

  test('renormalises probabilities from a softmax model', () {
    final scores = scoreLabels(
      [0.6, 0.1, 0.3],
      spec({'dtype': 'float32', 'activation': 'softmax'}),
      {1: 'a', 2: 'b'},
    );

    expect([for (final s in scores) s.visualLabel], ['b', 'a']);
    expect(scores.first.score, closeTo(0.75, 1e-9));
  });

  test('refuses probabilities that are all zero', () {
    expect(
      () => scoreLabels(
        [1, 0, 0],
        spec({'activation': 'softmax'}),
        {1: 'a', 2: 'b'},
      ),
      _corrupt,
    );
  });

  test('refuses values that are not finite', () {
    expect(
      () => scoreLabels([double.nan], spec({'dtype': 'float32'}), {0: 'a'}),
      _corrupt,
    );
  });

  test('refuses to score nothing', () {
    expect(() => scoreLabels(raw, spec(), {}), throwsArgumentError);
  });
}
