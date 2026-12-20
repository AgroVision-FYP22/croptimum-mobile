import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Minimal payload with claims, standing in for the real payload types.
final class TestPayload implements TaskPayload, HasClaims {
  TestPayload(this.note, {this.claims = const []});

  static TestPayload fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final value = TestPayload(
      r.requireString('note'),
      claims: r.requireList('claims', Claim.fromJson),
    );
    r.done();
    return value;
  }

  final String note;

  @override
  final List<Claim> claims;

  @override
  String get payloadType => 'Test';

  @override
  Map<String, Object?> toJson() => {
    'note': note,
    'claims': [for (final claim in claims) claim.toJson()],
  };
}

/// Decoders that know only [TestPayload].
final PayloadDecoders testDecoders = PayloadDecoders({
  'Test': TestPayload.fromJson,
});
