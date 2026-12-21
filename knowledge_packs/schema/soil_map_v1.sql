-- Soil map pack, schema version 1.
-- Written by knowledge_packs/tools/build_soil_map_pack.py; read by croptimum_knowledge.
PRAGMA user_version = 1;

-- Keys: packId, packVersion, kbVersion, reviewStatus, schemaVersion, createdAt,
-- gridOriginLon, gridOriginLat, gridResolution, gridCols, gridRows.
-- A cell's id is row * gridCols + col, counted from the north-west corner.
CREATE TABLE pack_info (key TEXT PRIMARY KEY, value TEXT NOT NULL);

CREATE TABLE source (
  source_id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  publisher TEXT NOT NULL,
  url TEXT NOT NULL,
  snapshot_date TEXT NOT NULL,
  sha256 TEXT NOT NULL
);

-- Agro-ecological regions.
CREATE TABLE zone (
  zone_id INTEGER PRIMARY KEY,
  code TEXT NOT NULL,
  climatic_zone TEXT NOT NULL CHECK (climatic_zone IN ('wet', 'intermediate', 'dry')),
  elevation_band TEXT NOT NULL CHECK (elevation_band IN ('low', 'mid', 'up')),
  terrain TEXT,
  major_soil TEXT,
  land_use TEXT,
  rainfall_mm INTEGER
);

-- One grid cell. Suffixes 1 to 5 are the depths 0-5, 5-15, 15-30, 30-60 and
-- 60-100 cm. Scales: ph and bd in hundredths; fc and wp in thousandths
-- (cm3/cm3); clay, sand, silt and oc in tenths of a percent; cec in tenths of a
-- cmol/kg. Null means no value. zone_id is the region holding the cell centre.
CREATE TABLE soil_cell (
  cell_id INTEGER PRIMARY KEY,
  zone_id INTEGER REFERENCES zone (zone_id),
  ph_1 INTEGER, ph_2 INTEGER, ph_3 INTEGER, ph_4 INTEGER, ph_5 INTEGER,
  cec_1 INTEGER, cec_2 INTEGER, cec_3 INTEGER, cec_4 INTEGER, cec_5 INTEGER,
  clay_1 INTEGER, clay_2 INTEGER, clay_3 INTEGER, clay_4 INTEGER, clay_5 INTEGER,
  sand_1 INTEGER, sand_2 INTEGER, sand_3 INTEGER, sand_4 INTEGER, sand_5 INTEGER,
  silt_1 INTEGER, silt_2 INTEGER, silt_3 INTEGER, silt_4 INTEGER, silt_5 INTEGER,
  oc_1 INTEGER, oc_2 INTEGER, oc_3 INTEGER, oc_4 INTEGER, oc_5 INTEGER,
  bd_1 INTEGER, bd_2 INTEGER, bd_3 INTEGER, bd_4 INTEGER, bd_5 INTEGER,
  fc_1 INTEGER, fc_2 INTEGER, fc_3 INTEGER, fc_4 INTEGER, fc_5 INTEGER,
  wp_1 INTEGER, wp_2 INTEGER, wp_3 INTEGER, wp_4 INTEGER, wp_5 INTEGER
);
