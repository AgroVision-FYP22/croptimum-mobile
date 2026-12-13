-- Design DDL, schema 1. One private database per account or guest vault.
PRAGMA foreign_keys = ON;
BEGIN IMMEDIATE;
CREATE TABLE session (
  id TEXT PRIMARY KEY NOT NULL, remote_id TEXT UNIQUE,
  server_version INTEGER, deleted_at TEXT
);
CREATE TABLE turn (
  id TEXT PRIMARY KEY NOT NULL, session_id TEXT NOT NULL REFERENCES session ON DELETE CASCADE,
  parent_id TEXT, owner TEXT NOT NULL, mode TEXT NOT NULL,
  head INTEGER NOT NULL CHECK(head > 0), created_at TEXT NOT NULL,
  CHECK ((owner='phone' AND mode IN ('mobile','hybrid')) OR
         (owner='server' AND mode='cloud'))
);
CREATE TRIGGER fixed_owner BEFORE UPDATE OF owner,mode ON turn
WHEN NEW.owner<>OLD.owner OR NEW.mode<>OLD.mode
BEGIN SELECT RAISE(ABORT,'turn owner and mode are immutable'); END;
CREATE TABLE revision (
  turn_id TEXT NOT NULL REFERENCES turn ON DELETE CASCADE,
  rev INTEGER NOT NULL CHECK(rev > 0), base_rev INTEGER, state TEXT NOT NULL,
  plan_json TEXT, policy_json TEXT NOT NULL, deadline_at TEXT NOT NULL,
  counters_json TEXT NOT NULL, PRIMARY KEY(turn_id,rev)
);
CREATE TABLE task (
  turn_id TEXT NOT NULL, rev INTEGER NOT NULL, id TEXT NOT NULL, op TEXT NOT NULL,
  state TEXT NOT NULL, invocation TEXT, current_request TEXT, output_key TEXT,
  output_version INTEGER, reason TEXT,
  PRIMARY KEY(turn_id,rev,id),
  FOREIGN KEY(turn_id,rev) REFERENCES revision ON DELETE CASCADE
);
CREATE TABLE attempt (
  request_id TEXT PRIMARY KEY NOT NULL, turn_id TEXT NOT NULL, rev INTEGER NOT NULL,
  task_id TEXT NOT NULL, invocation TEXT NOT NULL, attempt_no INTEGER NOT NULL,
  site TEXT NOT NULL, impl TEXT NOT NULL, digest TEXT NOT NULL,
  status TEXT NOT NULL, deadline_at TEXT NOT NULL, error_code TEXT,
  UNIQUE(invocation,attempt_no),
  FOREIGN KEY(turn_id,rev,task_id) REFERENCES task ON DELETE CASCADE
);
CREATE UNIQUE INDEX one_commit ON attempt(invocation) WHERE status='accepted';
CREATE TABLE entry (
  turn_id TEXT NOT NULL REFERENCES turn ON DELETE CASCADE, key TEXT NOT NULL,
  version INTEGER NOT NULL CHECK(version>0), written_rev INTEGER NOT NULL,
  kind TEXT NOT NULL, schema_v INTEGER NOT NULL, digest TEXT NOT NULL,
  value_json TEXT NOT NULL, valid_until TEXT, PRIMARY KEY(turn_id,key,version),
  FOREIGN KEY(turn_id,written_rev) REFERENCES revision ON DELETE CASCADE
);
CREATE TABLE binding (
  turn_id TEXT NOT NULL, rev INTEGER NOT NULL, key TEXT NOT NULL, version INTEGER NOT NULL,
  PRIMARY KEY(turn_id,rev,key),
  FOREIGN KEY(turn_id,rev) REFERENCES revision ON DELETE CASCADE,
  FOREIGN KEY(turn_id,key,version) REFERENCES entry ON DELETE CASCADE
);
CREATE TABLE dependency (
  turn_id TEXT NOT NULL, rev INTEGER NOT NULL, reader TEXT NOT NULL,
  key TEXT NOT NULL, version INTEGER NOT NULL,
  PRIMARY KEY(turn_id,rev,reader,key),
  FOREIGN KEY(turn_id,rev,reader) REFERENCES task ON DELETE CASCADE,
  FOREIGN KEY(turn_id,key,version) REFERENCES entry ON DELETE CASCADE
);
CREATE INDEX readers ON dependency(turn_id,rev,key,version);
CREATE TABLE artifact (
  id TEXT PRIMARY KEY NOT NULL, digest TEXT NOT NULL, private_path TEXT NOT NULL,
  mime TEXT NOT NULL, bytes INTEGER NOT NULL CHECK(bytes>=0), expires_at TEXT
);
CREATE TABLE attachment (
  turn_id TEXT NOT NULL REFERENCES turn ON DELETE CASCADE,
  artifact_id TEXT NOT NULL REFERENCES artifact, PRIMARY KEY(turn_id,artifact_id)
);
CREATE TABLE event (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, turn_id TEXT NOT NULL, rev INTEGER NOT NULL,
  kind TEXT NOT NULL, task_id TEXT, at_utc TEXT NOT NULL, public_json TEXT NOT NULL,
  FOREIGN KEY(turn_id,rev) REFERENCES revision ON DELETE CASCADE
);
CREATE TABLE message (
  id TEXT PRIMARY KEY NOT NULL, turn_id TEXT NOT NULL, rev INTEGER NOT NULL,
  role TEXT NOT NULL, public_json TEXT NOT NULL, created_at TEXT NOT NULL,
  UNIQUE(turn_id,rev,role),
  FOREIGN KEY(turn_id,rev) REFERENCES revision ON DELETE CASCADE
);
CREATE TABLE outbox (
  operation_id TEXT PRIMARY KEY NOT NULL, session_id TEXT NOT NULL REFERENCES session ON DELETE CASCADE,
  base_version INTEGER, kind TEXT NOT NULL, body_json TEXT NOT NULL,
  status TEXT NOT NULL, next_at TEXT, tries INTEGER NOT NULL DEFAULT 0
);
PRAGMA user_version = 1;
COMMIT;
