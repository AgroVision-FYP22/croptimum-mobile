-- Disease knowledge pack, schema version 1.
-- Written by knowledge_packs/tools/build_disease_pack.py; read by croptimum_knowledge.
PRAGMA user_version = 1;

-- Keys: packId, packVersion, kbVersion, reviewStatus, schemaVersion, createdAt.
CREATE TABLE pack_info (key TEXT PRIMARY KEY, value TEXT NOT NULL);

-- Where passages and distinctions come from.
CREATE TABLE source (
  source_id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  publisher TEXT NOT NULL,
  url TEXT NOT NULL,
  version TEXT NOT NULL,
  sha256 TEXT NOT NULL,
  retrieved_at TEXT NOT NULL
);

-- Diseases, pests and healthy classes from the ontology.
CREATE TABLE subject (
  subject_id TEXT PRIMARY KEY,
  crop TEXT NOT NULL,
  display_name TEXT NOT NULL,
  pathogen TEXT,
  visual_label TEXT UNIQUE,
  is_pest INTEGER NOT NULL,
  is_healthy INTEGER NOT NULL,
  has_visual_class INTEGER NOT NULL
);

CREATE TABLE subject_alias (
  subject_id TEXT NOT NULL REFERENCES subject,
  alias_norm TEXT NOT NULL,
  PRIMARY KEY (subject_id, alias_norm)
);

-- Written differences between two subjects that are easy to confuse.
CREATE TABLE distinction (
  subject_a TEXT NOT NULL REFERENCES subject,
  subject_b TEXT NOT NULL REFERENCES subject,
  text TEXT NOT NULL,
  source_id TEXT NOT NULL REFERENCES source,
  PRIMARY KEY (subject_a, subject_b)
);

-- row_id is the rowid of the matching passage_fts row. It is declared so that
-- VACUUM cannot renumber it.
CREATE TABLE passage (
  row_id INTEGER PRIMARY KEY,
  passage_id TEXT NOT NULL UNIQUE,
  subject_id TEXT NOT NULL REFERENCES subject,
  crop TEXT NOT NULL,
  section TEXT NOT NULL,
  ordinal INTEGER NOT NULL,
  body TEXT NOT NULL,
  sha256 TEXT NOT NULL,
  source_id TEXT NOT NULL REFERENCES source
);

-- Contentless index: join passage_fts.rowid to passage.row_id.
CREATE VIRTUAL TABLE passage_fts USING fts5(
  title, aliases, body,
  content='',
  tokenize='unicode61 remove_diacritics 0'
);

CREATE VIRTUAL TABLE alias_fts USING fts5(
  alias_norm, subject_id UNINDEXED,
  tokenize='unicode61 remove_diacritics 0'
);
