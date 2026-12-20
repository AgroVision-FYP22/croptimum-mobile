import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

/// Matches a decode failure reported at [path].
Matcher throwsDecodeAt(String path) =>
    throwsA(isA<DecodeException>().having((e) => e.path, 'path', path));
