import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';

/// The two offline soil packs, opened and verified.
typedef SoilPacks = ({SoilKnowledge knowledge, SoilMap map});

/// What happened when the soil packs were opened. The agent is registered
/// only on [SoilPacksOutcome.opened].
enum SoilPacksOutcome { opened, missing, unusable }

/// Opens the soil packs under `<root>/packs/soil` and `<root>/packs/soil_map`.
///
/// Each folder holds the pack and its `manifest.json`, as the pack builders
/// write them. Getting them onto the phone (bundling or a download when
/// online) is separate; this only reads what is there.
///
/// Missing packs are normal before the first download, so they give
/// [SoilPacksOutcome.missing]. A pack that fails its checks gives
/// [SoilPacksOutcome.unusable] with the reason, so the caller can report it;
/// the soil agent is left out rather than reading a damaged pack.
Future<({SoilPacksOutcome outcome, SoilPacks? packs, String? reason})>
openSoilPacks(String root) async {
  String path(String folder, String file) =>
      [root, 'packs', folder, file].join(Platform.pathSeparator);
  final knowledgePack = path('soil', 'soil_knowledge.sqlite');
  final knowledgeManifest = path('soil', 'manifest.json');
  final mapPack = path('soil_map', 'soil_map.sqlite');
  final mapManifest = path('soil_map', 'manifest.json');
  final files = [knowledgePack, knowledgeManifest, mapPack, mapManifest];
  for (final file in files) {
    if (!File(file).existsSync()) {
      return (outcome: SoilPacksOutcome.missing, packs: null, reason: null);
    }
  }
  try {
    final knowledge = await SqliteSoilKnowledge.open(
      knowledgePack,
      knowledgeManifest,
    );
    try {
      final map = await SqliteSoilMap.open(mapPack, mapManifest);
      return (
        outcome: SoilPacksOutcome.opened,
        packs: (knowledge: knowledge, map: map) as SoilPacks,
        reason: null,
      );
    } on Object {
      knowledge.close();
      rethrow;
    }
  } on PortException catch (e) {
    return (
      outcome: SoilPacksOutcome.unusable,
      packs: null,
      reason: e.toString(),
    );
  }
}
