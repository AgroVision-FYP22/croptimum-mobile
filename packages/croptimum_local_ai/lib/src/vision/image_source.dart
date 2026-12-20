import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Where photo bytes come from. The app supplies it.
abstract interface class ArtifactStore {
  /// The bytes behind [ref].
  Future<Uint8List> read(ArtifactRef ref);
}
