import hashlib
import json
import shutil
import sqlite3
import unicodedata
from contextlib import closing
from pathlib import Path

import pytest
import yaml

import build_disease_pack as pack

FIXTURES = Path(__file__).parent / "fixtures"
COMMIT = "0123456789abcdef0123456789abcdef01234567"


@pytest.fixture
def inputs(tmp_path: Path) -> Path:
    folder = tmp_path / "inputs"
    shutil.copytree(FIXTURES, folder)
    return folder


def build(inputs: Path, out_dir: Path, **overrides) -> dict:
    arguments = {
        "ontology": inputs / "ontology.yaml",
        "chunks": inputs / "chunks.jsonl",
        "treatments": inputs / "treatments.json",
        "sources": inputs / "sources.json",
        "out_dir": out_dir,
        "pack_version": "0.1.0",
        "created_at": "2026-02-03T04:05:06Z",
        "source_commit": COMMIT,
    }
    return pack.build_pack(**{**arguments, **overrides})


def query(out_dir: Path, sql: str, parameters: tuple = ()) -> list[tuple]:
    with closing(sqlite3.connect(out_dir / pack.PACK_FILE)) as connection:
        return connection.execute(sql, parameters).fetchall()


def edit_chunks(inputs: Path, edit) -> None:
    path = inputs / "chunks.jsonl"
    chunks = [json.loads(line) for line in path.read_text("utf-8").splitlines()]
    edit(chunks)
    path.write_text("".join(json.dumps(c) + "\n" for c in chunks), "utf-8")


def edit_ontology(inputs: Path, edit) -> None:
    path = inputs / "ontology.yaml"
    records = yaml.safe_load(path.read_text("utf-8"))
    edit(records)
    path.write_text(yaml.safe_dump(records), "utf-8")


def edit_sources(inputs: Path, edit) -> None:
    path = inputs / "sources.json"
    document = json.loads(path.read_text("utf-8"))
    edit(document["sources"])
    path.write_text(json.dumps(document), "utf-8")


def edit_treatments(inputs: Path, edit) -> None:
    path = inputs / "treatments.json"
    document = json.loads(path.read_text("utf-8"))
    edit(document["diseases"])
    path.write_text(json.dumps(document), "utf-8")


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def test_stores_pack_info_and_schema_version(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    assert query(tmp_path / "out", "PRAGMA user_version") == [(2,)]
    assert dict(query(tmp_path / "out", "SELECT key, value FROM pack_info")) == {
        "packId": "croptimum.disease",
        "packVersion": "0.1.0",
        "kbVersion": "test-1",
        "reviewStatus": "unreviewed",
        "schemaVersion": "2",
        "createdAt": "2026-02-03T04:05:06.000Z",
    }


def test_stores_subjects_with_their_flags(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    rows = query(
        tmp_path / "out",
        "SELECT subject_id, visual_label, is_pest, is_healthy, has_visual_class "
        "FROM subject ORDER BY subject_id",
    )
    assert rows == [
        ("POT_HEALTHY", "Potato___healthy", 0, 1, 1),
        ("TOM_GREY_SPOT", None, 0, 0, 0),
        ("TOM_RING_SPOT", "Tomato___Ring_spot", 0, 0, 1),
        ("TOM_TINY_MITE", "Tomato___Tiny_mite With_space", 1, 0, 1),
    ]


def test_aliases_include_name_and_id_and_are_normalised_once(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    sql = "SELECT alias_norm FROM subject_alias WHERE subject_id = ? ORDER BY 1"
    assert query(tmp_path / "out", sql, ("TOM_RING_SPOT",)) == [
        ("ring spot",),
        ("spot",),
        ("tom ring spot",),
        ("tomato ring spot",),
    ]
    assert ("café spot",) in query(tmp_path / "out", sql, ("TOM_GREY_SPOT",))


def test_passages_are_nfc_hashed_and_ordered_by_ordinal(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    rows = query(
        tmp_path / "out",
        "SELECT passage_id, ordinal, body, sha256, source_id FROM passage "
        "WHERE subject_id = 'TOM_RING_SPOT' ORDER BY row_id",
    )
    assert [(row[0], row[1], row[4]) for row in rows] == [
        ("test:tomato#ring-spot:symptoms:0", 0, "test-tomato"),
        ("test:tomato#ring-spot:symptoms:1", 1, "test-tomato"),
    ]
    body = rows[0][2]
    assert body == unicodedata.normalize("NFC", body)
    assert rows[0][3] == sha256(body.encode())


def test_records_provenance_for_each_source(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    rows = query(
        tmp_path / "out",
        "SELECT source_id, version, sha256, retrieved_at FROM source ORDER BY 1",
    )
    ontology_hash = sha256((inputs / "ontology.yaml").read_bytes())
    treatments_hash = sha256((inputs / "treatments.json").read_bytes())
    assert rows == [
        ("test-book", COMMIT, treatments_hash, "2026-01-04T00:00:00.000Z"),
        ("test-ontology", COMMIT, ontology_hash, "2026-01-03T00:00:00.000Z"),
        ("test-tomato", "test-1", "1" * 64, "2026-01-02T00:00:00.000Z"),
    ]


def test_distinctions_cite_the_ontology(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    rows = query(
        tmp_path / "out",
        "SELECT subject_a, subject_b, source_id FROM distinction ORDER BY 1",
    )
    assert rows == [
        ("TOM_GREY_SPOT", "TOM_RING_SPOT", "test-ontology"),
        ("TOM_RING_SPOT", "TOM_GREY_SPOT", "test-ontology"),
    ]


def test_leaves_out_and_counts_chemical_and_note_passages(inputs, tmp_path):
    manifest = build(inputs, tmp_path / "out")
    assert manifest["coverage"] == {
        "crops": ["potato", "tomato"],
        "subjects": 4,
        "visualLabels": 3,
        "passages": 3,
        "excludedPassages": 1,
        "placeholderPassages": 2,
        "treatments": 2,
        "treatedSubjects": 1,
    }
    sections = query(tmp_path / "out", "SELECT DISTINCT section FROM passage")
    assert sorted(sections) == [("cultural_control",), ("symptoms",)]


@pytest.mark.parametrize(
    "marker", [b"MARKERCHEMICAL", b"markerchemical", b"MARKERNOTES", b"MARKERCHEMKEY"]
)
def test_left_out_text_is_nowhere_in_the_pack_bytes(inputs, tmp_path, marker):
    build(inputs, tmp_path / "out")
    assert marker not in (tmp_path / "out" / pack.PACK_FILE).read_bytes()


@pytest.mark.parametrize("note", sorted(pack.PLACEHOLDER_NOTES))
def test_leaves_out_each_known_placeholder_note(inputs, tmp_path, note):
    edit_chunks(inputs, lambda chunks: chunks[0].update(text=note))
    coverage = build(inputs, tmp_path / "out")["coverage"]
    assert (coverage["passages"], coverage["placeholderPassages"]) == (2, 3)


@pytest.mark.parametrize(
    "text",
    [
        "Apply mulch, although the source page does not say when.",
        "not stated on the source page. Remove infected plants.",
        "not stated on the source page\nRemove infected plants.",
        "not stated on the source page.",
        "Not stated on the source page",
        "the source page lists no resistant varieties",
        "the source page's management section suggests crop rotation",
    ],
)
def test_rejects_a_passage_mixing_a_note_with_other_text(inputs, tmp_path, text):
    edit_chunks(inputs, lambda chunks: chunks[0].update(text=text))
    with pytest.raises(pack.BuildError, match="not a known placeholder note"):
        build(inputs, tmp_path / "out")
    assert not (tmp_path / "out").exists()


@pytest.mark.parametrize(
    ("edit", "message"),
    [
        (lambda c: c[0].update(disease_id="TOM_UNKNOWN"), "unknown disease_id"),
        (lambda c: c[0].update(crop="potato"), "differs from the ontology crop"),
        (lambda c: c[1].update(chunk_id=c[0]["chunk_id"]), "duplicate chunk_id"),
        (lambda c: c[0].update(text="  "), "'text' must be non-empty"),
        (lambda c: c[0].update(section_type="dosage"), "unknown section_type"),
        (lambda c: c[0].update(source_url="https://x.test/"), "not in sources.json"),
        (lambda c: c[0].update(chunk_id="no-ordinal"), "must end with"),
        (lambda c: c[0].update(content_hash="abc"), "content_hash must be"),
        (lambda c: c[0].update(content_hash="sha256:" + "2" * 64), "differs within"),
        (lambda c: c[0].update(kb_version="test-2"), "mixed kb_version"),
        (lambda c: c[0].pop("text"), "'text' must be non-empty"),
        (lambda c: c.clear(), "file is empty"),
    ],
)
def test_rejects_an_invalid_chunk(inputs, tmp_path, edit, message):
    edit_chunks(inputs, edit)
    with pytest.raises(pack.BuildError, match=message):
        build(inputs, tmp_path / "out")
    assert not (tmp_path / "out").exists()


@pytest.mark.parametrize(
    ("edit", "message"),
    [
        (lambda r: r[1].update(disease_id="TOM_RING_SPOT"), "duplicate disease_id"),
        (lambda r: r[2].update(pv_label="Tomato___Ring_spot"), "duplicate pv_label"),
        (lambda r: r[0].update(pv_label=None), "without a pv_label"),
        (
            lambda r: r[0].update(distinguishing_from={"TOM_UNKNOWN": "text"}),
            "unknown disease_id 'TOM_UNKNOWN'",
        ),
        (
            lambda r: r[0].update(distinguishing_from={"TOM_GREY_SPOT": ""}),
            "must be non-empty",
        ),
        (lambda r: r[0].update(crop="banana"), "unknown crop"),
        (lambda r: r[0].update(is_pest_not_disease="no"), "must be true or false"),
        (lambda r: r[0].update(doa_aliases=[""]), "aliases must be non-empty"),
        (lambda r: r[0].pop("display_name"), "'display_name' must be non-empty"),
    ],
)
def test_rejects_an_invalid_ontology(inputs, tmp_path, edit, message):
    edit_ontology(inputs, edit)
    with pytest.raises(pack.BuildError, match=message):
        build(inputs, tmp_path / "out")
    assert not (tmp_path / "out").exists()


def test_stores_spray_rows_word_for_word_in_order(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    rows = query(
        tmp_path / "out",
        "SELECT crop, product, actives, dilution_per_16l, rate_high_per_ha, "
        "phi_days, remarks, source_page, source_id FROM treatment ORDER BY ordinal",
    )
    assert rows[0] == (
        "tomato",
        "Testazole 10% WP",
        '["Testazole"]',
        "5 g",
        "200",
        "05",
        "At most three times.",
        9,
        "test-book",
    )
    assert [row[1] for row in rows] == ["Testazole 10% WP", "Testathrin 1% EC"]


def test_stores_the_other_ontology_fields_as_json(inputs, tmp_path):
    controls = [{"practice": "Weed the café field"}]
    edit_ontology(
        inputs, lambda r: r[0].update(cultural_controls=controls, vector=None)
    )
    build(inputs, tmp_path / "out")
    rows = query(
        tmp_path / "out", "SELECT subject_id, field, value FROM subject_detail"
    )
    assert [(row[0], row[1], json.loads(row[2])) for row in rows] == [
        ("TOM_RING_SPOT", "cultural_controls", controls)
    ]


@pytest.mark.parametrize(
    ("edit", "message"),
    [
        (lambda d: d.update(TOM_UNKNOWN={"rows": []}), "unknown disease_id"),
        (lambda d: d["TOM_RING_SPOT"]["rows"][0].update(actives=[]), "'actives'"),
        (
            lambda d: d["TOM_RING_SPOT"]["rows"][0].update(chemical_verbatim=""),
            "'chemical_verbatim' must be non-empty",
        ),
        (
            lambda d: d["TOM_RING_SPOT"]["rows"][0].update(
                dilution_per_16l=None, rate_low_foliage=None
            ),
            "has no amount",
        ),
    ],
)
def test_rejects_an_invalid_spray_row(inputs, tmp_path, edit, message):
    edit_treatments(inputs, edit)
    with pytest.raises(pack.BuildError, match=message):
        build(inputs, tmp_path / "out")
    assert not (tmp_path / "out").exists()


@pytest.mark.parametrize(
    ("edit", "message"),
    [
        (lambda s: s[1].update(sourceId="test-tomato"), "duplicate source_id"),
        (lambda s: s[1].update(url=s[0]["url"]), "duplicate url"),
        (lambda s: s.pop(1), "exactly one entry"),
        (lambda s: s[0].update(snapshotDate="yesterday"), "YYYY-MM-DD"),
        (lambda s: s[0].update(snapshotDate="2026-8-5"), "YYYY-MM-DD"),
        (lambda s: s[0].update(snapshotDate="2026-02-30"), "YYYY-MM-DD"),
        (lambda s: s[0].update(reviewStatus="ok"), "unknown reviewStatus"),
        (lambda s: s[0].pop("title"), "'title' must be non-empty"),
    ],
)
def test_rejects_invalid_source_metadata(inputs, tmp_path, edit, message):
    edit_sources(inputs, edit)
    with pytest.raises(pack.BuildError, match=message):
        build(inputs, tmp_path / "out")
    assert not (tmp_path / "out").exists()


@pytest.mark.parametrize(
    ("overrides", "message"),
    [
        ({"pack_version": "1.0"}, "--pack-version"),
        ({"created_at": "2026-02-03T04:05:06+05:30"}, "--created-at"),
        ({"created_at": "2026-13-03T04:05:06Z"}, "--created-at"),
        ({"created_at": "2026-8-5T04:05:06Z"}, "--created-at"),
        ({"created_at": "2026-02-03T04:05:60Z"}, "--created-at"),
        ({"created_at": "2026-02-03T04:05:61Z"}, "--created-at"),
        ({"source_commit": "9f157e6"}, "--source-commit"),
    ],
)
def test_rejects_an_invalid_argument(inputs, tmp_path, overrides, message):
    with pytest.raises(pack.BuildError, match=message):
        build(inputs, tmp_path / "out", **overrides)
    assert not (tmp_path / "out").exists()


def test_says_when_sqlite_has_no_fts5():
    class WithoutFts5:
        def execute(self, sql):
            raise sqlite3.OperationalError("no such module: fts5")

        def close(self):
            pass

    with pytest.raises(pack.BuildError, match="no FTS5 support"):
        pack.require_fts5(lambda path: WithoutFts5())


def test_two_builds_give_identical_bytes(inputs, tmp_path):
    build(inputs, tmp_path / "first")
    build(inputs, tmp_path / "second")
    for name in (pack.PACK_FILE, pack.MANIFEST_FILE):
        first = (tmp_path / "first" / name).read_bytes()
        assert first == (tmp_path / "second" / name).read_bytes()


def test_rebuilding_replaces_the_pack_and_leaves_no_other_files(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    build(inputs, tmp_path / "out", pack_version="0.2.0")
    names = sorted(path.name for path in (tmp_path / "out").iterdir())
    assert names == [pack.PACK_FILE, pack.MANIFEST_FILE]
    sql = "SELECT value FROM pack_info WHERE key = 'packVersion'"
    assert query(tmp_path / "out", sql) == [("0.2.0",)]


def test_alias_index_finds_an_alias(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    rows = query(
        tmp_path / "out",
        "SELECT DISTINCT subject_id FROM alias_fts WHERE alias_fts MATCH ?",
        ('"grey"',),
    )
    assert rows == [("TOM_GREY_SPOT",)]


def test_passage_index_joins_back_to_the_passage(inputs, tmp_path):
    build(inputs, tmp_path / "out")
    rows = query(
        tmp_path / "out",
        "SELECT passage.passage_id FROM passage_fts "
        "JOIN passage ON passage.row_id = passage_fts.rowid "
        "WHERE passage_fts MATCH ?",
        ('body : "zigzags"',),
    )
    assert rows == [("test:tomato#ring-spot:symptoms:1",)]


def test_manifest_describes_the_pack_and_its_inputs(inputs, tmp_path):
    returned = build(inputs, tmp_path / "out")
    manifest = json.loads((tmp_path / "out" / pack.MANIFEST_FILE).read_text("utf-8"))
    assert manifest == returned
    assert manifest["rightsStatus"] == "unconfirmed"
    data = (tmp_path / "out" / pack.PACK_FILE).read_bytes()
    assert manifest["files"] == [
        {"path": pack.PACK_FILE, "bytes": len(data), "sha256": sha256(data)}
    ]
    assert manifest["inputs"] == {
        "repository": "product-agrovision",
        "commit": COMMIT,
        "files": [
            {
                "path": name,
                "bytes": len((inputs / name).read_bytes()),
                "sha256": sha256((inputs / name).read_bytes()),
            }
            for name in ("chunks.jsonl", "ontology.yaml", "treatments.json")
        ]
        + [{"path": "cloud/spray.json", "bytes": 3, "sha256": "3" * 64}],
    }


def command_line(inputs: Path, out_dir: Path) -> list[str]:
    """Every argument except the pack version."""
    return [
        f"--ontology={inputs / 'ontology.yaml'}",
        f"--chunks={inputs / 'chunks.jsonl'}",
        f"--treatments={inputs / 'treatments.json'}",
        f"--sources={inputs / 'sources.json'}",
        f"--out-dir={out_dir}",
        "--created-at=2026-02-03T04:05:06Z",
        f"--source-commit={COMMIT}",
    ]


@pytest.mark.parametrize(
    "schema",
    [
        None,
        b"CREATE TABLE (",
        b"\xff\xfe\xfd",
        # Valid SQL without the tables, so the first insert fails.
        b"PRAGMA user_version = 1;",
    ],
    ids=["missing", "bad-sql", "not-utf8", "no-tables"],
)
def test_command_line_reports_schema_and_database_errors(
    inputs, tmp_path, capsys, monkeypatch, schema
):
    path = tmp_path / "schema.sql"
    if schema is not None:
        path.write_bytes(schema)
    monkeypatch.setattr(pack, "SCHEMA_PATH", path)
    arguments = command_line(inputs, tmp_path / "out")
    assert pack.main([*arguments, "--pack-version=0.1.0"]) == 1
    assert capsys.readouterr().err.startswith("error: ")
    assert not list((tmp_path / "out").iterdir())


def test_command_line_reports_errors_and_success(inputs, tmp_path, capsys):
    arguments = command_line(inputs, tmp_path / "out")
    assert pack.main([*arguments, "--pack-version=bad"]) == 1
    assert "error: --pack-version" in capsys.readouterr().err
    assert pack.main([*arguments, "--pack-version=0.1.0"]) == 0
    assert '"passages": 3' in capsys.readouterr().out


@pytest.mark.parametrize(
    "vector",
    json.loads((FIXTURES / "alias_norm_vectors.json").read_text("utf-8")),
    ids=lambda vector: ascii(vector["input"]),
)
def test_normalises_aliases_like_the_shared_vectors(vector):
    assert pack.normalize_alias(vector["input"]) == vector["expected"]
