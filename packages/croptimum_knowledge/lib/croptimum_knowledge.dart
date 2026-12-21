/// Offline knowledge packs, retrieval and evidence provenance.
library;

export 'src/disease/disease_pack.dart';
export 'src/pest/pest_knowledge.dart';
export 'src/soil/sqlite_soil_knowledge.dart'
    show SqliteSoilKnowledge, buildAnyWordQuery;
export 'src/soil/sqlite_soil_map.dart';
