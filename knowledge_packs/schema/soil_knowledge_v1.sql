-- Soil knowledge pack, schema version 1.
-- Written by knowledge_packs/tools/build_soil_knowledge_pack.py; read by croptimum_knowledge.
PRAGMA user_version = 1;

-- Keys: packId, packVersion, kbVersion, reviewStatus, schemaVersion, createdAt.
CREATE TABLE pack_info (key TEXT PRIMARY KEY, value TEXT NOT NULL);

-- One knowledge-base page or reference table.
CREATE TABLE source (
  source_id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  publisher TEXT NOT NULL,
  url TEXT NOT NULL,
  snapshot_date TEXT NOT NULL,
  sha256 TEXT NOT NULL
);

-- A crop with a fertilizer schedule or a stated pH range. The pH numbers are
-- read from ph_quote, which appears word for word in the source.
CREATE TABLE crop (
  crop_id TEXT PRIMARY KEY,
  display_name TEXT NOT NULL,
  ph_min_tenths INTEGER,
  ph_max_tenths INTEGER,
  ph_quote TEXT,
  ph_source_id TEXT REFERENCES source (source_id),
  CHECK ((ph_min_tenths IS NULL) = (ph_max_tenths IS NULL)),
  CHECK (ph_min_tenths IS NULL OR ph_min_tenths <= ph_max_tenths)
);

-- Names a farmer may use for a crop, normalised (NFC, lowercase, spaces collapsed).
CREATE TABLE crop_alias (
  alias_norm TEXT NOT NULL,
  crop_id TEXT NOT NULL REFERENCES crop (crop_id),
  PRIMARY KEY (alias_norm, crop_id)
);

-- One published fertilizer table, or one variety-age group of the paddy matrix.
-- Conditions are null when the table does not depend on them. zones, districts
-- and excluded_districts are comma-separated lists.
CREATE TABLE schedule (
  schedule_id TEXT PRIMARY KEY,
  ordinal INTEGER NOT NULL,
  label TEXT NOT NULL,
  unit TEXT NOT NULL CHECK (unit IN ('kg_ha', 'g_plant')),
  source_id TEXT NOT NULL REFERENCES source (source_id),
  locator TEXT NOT NULL,
  zones TEXT,
  water TEXT CHECK (water IN ('irrigated', 'rainfed')),
  cropping TEXT CHECK (cropping IN ('upland', 'rice_based')),
  districts TEXT,
  excluded_districts TEXT,
  growth_habit TEXT CHECK (growth_habit IN ('pole', 'bush')),
  variety_age_tenths INTEGER,
  note TEXT
);

CREATE TABLE schedule_crop (
  schedule_id TEXT NOT NULL REFERENCES schedule (schedule_id),
  crop_id TEXT NOT NULL REFERENCES crop (crop_id),
  PRIMARY KEY (schedule_id, crop_id)
);

-- One fertilizer at one stage. amount_tenths is null when the table marks the
-- fertilizer as not applied at that stage; a fertilizer the table has no column
-- for has no row. cell_text is the cell as published.
CREATE TABLE application (
  schedule_id TEXT NOT NULL REFERENCES schedule (schedule_id),
  stage_ordinal INTEGER NOT NULL,
  stage TEXT NOT NULL,
  fertilizer TEXT NOT NULL
    CHECK (fertilizer IN ('urea', 'tsp', 'mop', 'zinc_sulphate', 'kieserite')),
  amount_tenths INTEGER CHECK (amount_tenths IS NULL OR amount_tenths > 0),
  soil_test_advised INTEGER NOT NULL CHECK (soil_test_advised IN (0, 1)),
  cell_text TEXT NOT NULL,
  PRIMARY KEY (schedule_id, stage_ordinal, fertilizer)
);

-- Agricultural lime to raise the top 15 cm to about pH 6.5, by starting pH and
-- texture. An international reference table, not validated for Sri Lanka.
CREATE TABLE lime_rate (
  ph_tenths INTEGER NOT NULL,
  texture TEXT NOT NULL CHECK (texture IN ('sandy_loam', 'loam', 'clay_loam')),
  kg_ha INTEGER NOT NULL CHECK (kg_ha > 0),
  source_id TEXT NOT NULL REFERENCES source (source_id),
  PRIMARY KEY (ph_tenths, texture)
);

-- Sections of the knowledge-base pages, for full-text search.
CREATE TABLE passage (
  row_id INTEGER PRIMARY KEY,
  source_id TEXT NOT NULL REFERENCES source (source_id),
  heading TEXT NOT NULL,
  ordinal INTEGER NOT NULL,
  body TEXT NOT NULL,
  sha256 TEXT NOT NULL
);

CREATE VIRTUAL TABLE passage_fts USING fts5(
  heading,
  body,
  content='',
  tokenize='porter unicode61 remove_diacritics 0'
);
