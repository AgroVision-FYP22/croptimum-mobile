"""Builds the offline disease knowledge pack from the cloud ontology and chunks.

The pack is a read-only SQLite file with FTS5 indexes, described by a manifest.
The same inputs and arguments give byte-identical output on one SQLite version.
"""

import argparse
import hashlib
import json
import os
import re
import sqlite3
import sys
import tempfile
import unicodedata
from collections.abc import Callable
from datetime import datetime
from pathlib import Path

import yaml

PACK_ID = "croptimum.disease"
SCHEMA_VERSION = 2
PACK_FILE = "disease_pack.sqlite"
MANIFEST_FILE = "manifest.json"
SOURCE_REPOSITORY = "product-agrovision"
SCHEMA_PATH = Path(__file__).resolve().parents[1] / "schema" / "disease_pack_v2.sql"

CROPS = ("capsicum", "paddy", "potato", "tomato")
# Left out as text: the same rows are stored as spray table rows (treatment).
EXCLUDED_SECTION = "chemical_control"
KINDS = ("page", "ontology", "book")
SECTIONS = (
    "symptoms",
    "cause",
    "conditions",
    "prevention",
    "cultural_control",
    "resistant_varieties",
    EXCLUDED_SECTION,
)

# Some passages are the scraper's note that the page says nothing, not guidance.
# Only these exact texts are left out. Any other mention of the source page fails
# the build, so that a person checks new or mixed wording.
NOTE_MARKER = "source page"
PLACEHOLDER_NOTES = frozenset(
    {
        "not stated on the source page",
        "no variety named on the source page for this disease",
        "no causal agent named on the source page",
        "no management/control section given on the source page for this disease",
        "no cultural practice given on the source page",
        (
            "no cultural practice named \u2014 the source page's management section "
            "only refers to fungicide seed treatment and spraying, without naming a "
            "specific product"
        ),
        "the source page does not distinguish prevention from cultural control",
        (
            "the source page's Disease Management entry names only the pathogen and "
            "management practices, no symptom description"
        ),
        (
            "the source page's Disease Management entry names only the causal viruses "
            "and management practices, no symptom description"
        ),
        (
            "the source page's management section for this disease is fungicide-only, "
            "no cultural practice given"
        ),
    }
)

# Ontology fields kept as JSON, for the same knowledge as the cloud agent.
DETAIL_FIELDS = (
    "confirmation_test",
    "cultural_controls",
    "distinguishing_question",
    "distinguishing_signs",
    "spread_speed",
    "symptom_features",
    "vector",
)
# Exported field -> column of the treatment table.
TREATMENT_COLUMNS = {
    "moa_group": "moa_group",
    "dilution_per_16l": "dilution_per_16l",
    "dilution_or_treatment": "dilution_or_treatment",
    "rate_single": "rate_single",
    "rate_low_foliage": "rate_low_per_ha",
    "rate_high_foliage": "rate_high_per_ha",
    "application_interval_days": "interval_days",
    "phi_days": "phi_days",
    "remarks": "remarks",
    "vector_of": "vector_of",
}

_SEMVER = re.compile(r"(0|[1-9]\d*)(\.(0|[1-9]\d*)){2}(-[0-9A-Za-z.-]+)?")
_DATE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
# Seconds stop at 59: leap seconds are not accepted.
_TIMESTAMP = re.compile(
    r"([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-5][0-9])(\.[0-9]{1,3})?Z"
)
_COMMIT = re.compile(r"[0-9a-f]{40}")
_CONTENT_HASH = re.compile(r"sha256:([0-9a-f]{64})")
_ORDINAL = re.compile(r":([0-9]+)$")


class BuildError(Exception):
    """An input or argument that must be fixed before a pack can be built."""


def nfc(text: str) -> str:
    return unicodedata.normalize("NFC", text)


def normalize_alias(text: str) -> str:
    """NFC, lowercase, trimmed, whitespace collapsed. The Dart reader must match."""
    return " ".join(nfc(text).lower().split())


def require_fts5(connect: Callable = sqlite3.connect) -> None:
    connection = connect(":memory:")
    try:
        connection.execute("CREATE VIRTUAL TABLE probe USING fts5(x)")
    except sqlite3.OperationalError as error:
        raise BuildError(
            "this Python's sqlite3 module has no FTS5 support; "
            "use a Python build whose SQLite includes FTS5"
        ) from error
    finally:
        connection.close()


def _text(record: dict, key: str, where: str) -> str:
    value = record.get(key)
    if not isinstance(value, str) or not value.strip():
        raise BuildError(f"{where}: '{key}' must be non-empty text")
    return nfc(value)


def _optional_text(record: dict, key: str, where: str) -> str | None:
    if record.get(key) is None:
        return None
    return _text(record, key, where)


def _flag(record: dict, key: str, where: str) -> bool:
    value = record.get(key)
    if not isinstance(value, bool):
        raise BuildError(f"{where}: '{key}' must be true or false")
    return value


def _choice(record: dict, key: str, allowed: tuple, where: str) -> str:
    value = _text(record, key, where)
    if value not in allowed:
        raise BuildError(f"{where}: unknown {key} '{value}'")
    return value


def _mapping(value: object, where: str) -> dict:
    if not isinstance(value, dict):
        raise BuildError(f"{where}: expected an object")
    return value


def load_sources(data: bytes) -> list[dict]:
    """Reads the committed source metadata (sources.json)."""
    try:
        document = json.loads(data.decode("utf-8-sig"))
    except ValueError as error:
        raise BuildError(f"sources.json: {error}") from error
    entries = _mapping(document, "sources.json").get("sources")
    if not isinstance(entries, list) or not entries:
        raise BuildError("sources.json: 'sources' must be a non-empty list")

    sources = []
    for index, entry in enumerate(entries):
        where = f"sources.json entry {index + 1}"
        entry = _mapping(entry, where)
        snapshot = _text(entry, "snapshotDate", where)
        try:
            # strptime alone also accepts unpadded dates such as 2026-8-5.
            if _DATE.fullmatch(snapshot) is None:
                raise ValueError(snapshot)
            datetime.strptime(snapshot, "%Y-%m-%d")
        except ValueError as error:
            raise BuildError(f"{where}: 'snapshotDate' must be YYYY-MM-DD") from error
        sources.append(
            {
                "source_id": _text(entry, "sourceId", where),
                "kind": _choice(entry, "kind", ("page", "ontology", "book"), where),
                "title": _text(entry, "title", where),
                "publisher": _text(entry, "publisher", where),
                "url": _text(entry, "url", where),
                "retrieved_at": f"{snapshot}T00:00:00.000Z",
                "review": _choice(
                    entry, "reviewStatus", ("reviewed", "unreviewed"), where
                ),
                "rights": _choice(
                    entry, "rightsStatus", ("confirmed", "unconfirmed"), where
                ),
            }
        )

    for key in ("source_id", "url"):
        values = [source[key] for source in sources]
        if len(values) != len(set(values)):
            raise BuildError(f"sources.json: duplicate {key}")
    for kind in ("ontology", "book"):
        if sum(source["kind"] == kind for source in sources) != 1:
            raise BuildError(f"sources.json: exactly one entry must have kind '{kind}'")
    return sources


def load_ontology(data: bytes) -> dict[str, dict]:
    """Reads diseases.yaml. Only the fields the pack needs are kept."""
    try:
        records = yaml.safe_load(data.decode("utf-8-sig"))
    except (ValueError, yaml.YAMLError) as error:
        raise BuildError(f"ontology: {error}") from error
    if not isinstance(records, list) or not records:
        raise BuildError("ontology: expected a non-empty list of records")

    subjects: dict[str, dict] = {}
    labels: set[str] = set()
    for index, record in enumerate(records):
        where = f"ontology record {index + 1}"
        record = _mapping(record, where)
        subject_id = _text(record, "disease_id", where)
        where = f"ontology {subject_id}"
        if subject_id in subjects:
            raise BuildError(f"{where}: duplicate disease_id")

        label = _optional_text(record, "pv_label", where)
        if label is not None:
            if label in labels:
                raise BuildError(f"{where}: duplicate pv_label '{label}'")
            labels.add(label)
        has_visual_class = _flag(record, "has_visual_class", where)
        if has_visual_class and label is None:
            raise BuildError(f"{where}: has_visual_class is true without a pv_label")

        display_name = _text(record, "display_name", where)
        aliases = record.get("doa_aliases")
        if not isinstance(aliases, list):
            raise BuildError(f"{where}: 'doa_aliases' must be a list")
        names = [*aliases, display_name, subject_id.replace("_", " ")]
        if not all(isinstance(name, str) and name.strip() for name in names):
            raise BuildError(f"{where}: aliases must be non-empty text")

        distinctions = record.get("distinguishing_from")
        if not isinstance(distinctions, dict):
            raise BuildError(f"{where}: 'distinguishing_from' must be a mapping")

        subjects[subject_id] = {
            "subject_id": subject_id,
            "crop": _choice(record, "crop", CROPS, where),
            "display_name": display_name,
            "pathogen": _optional_text(record, "pathogen", where),
            "visual_label": label if has_visual_class else None,
            "is_pest": _flag(record, "is_pest_not_disease", where),
            "is_healthy": subject_id.endswith("_HEALTHY"),
            "has_visual_class": has_visual_class,
            "aliases": sorted({normalize_alias(name) for name in names}),
            "distinctions": {
                other: _text(distinctions, other, f"{where} distinguishing_from")
                for other in distinctions
            },
            "details": {
                field: json.dumps(record[field], ensure_ascii=False, sort_keys=True)
                for field in DETAIL_FIELDS
                if record.get(field)
            },
        }

    for subject_id, subject in subjects.items():
        for other in subject["distinctions"]:
            if other not in subjects:
                raise BuildError(
                    f"ontology {subject_id}: distinguishing_from names "
                    f"unknown disease_id '{other}'"
                )
    return subjects


def load_chunks(
    data: bytes, subjects: dict[str, dict], sources: list[dict]
) -> tuple[list[dict], str, dict[str, str]]:
    """Reads and checks every chunk, including the ones that will be left out.

    Returns the chunks, their kb_version and the content hash of each source page.
    """
    pages = {s["url"]: s["source_id"] for s in sources if s["kind"] == "page"}
    chunks: list[dict] = []
    seen: set[str] = set()
    versions: set[str] = set()
    hashes: dict[str, str] = {}

    # Not splitlines(): it would also split on separators inside JSON strings.
    for number, line in enumerate(data.decode("utf-8-sig").split("\n"), start=1):
        if not line.strip():
            continue
        where = f"chunks line {number}"
        try:
            record = _mapping(json.loads(line), where)
        except json.JSONDecodeError as error:
            raise BuildError(f"{where}: {error}") from error
        passage_id = _text(record, "chunk_id", where)
        where = f"chunk {passage_id}"
        if passage_id in seen:
            raise BuildError(f"{where}: duplicate chunk_id")
        seen.add(passage_id)

        ordinal = _ORDINAL.search(passage_id)
        if ordinal is None:
            raise BuildError(f"{where}: chunk_id must end with ':<number>'")
        subject_id = _text(record, "disease_id", where)
        if subject_id not in subjects:
            raise BuildError(f"{where}: unknown disease_id '{subject_id}'")
        crop = _text(record, "crop", where)
        if crop != subjects[subject_id]["crop"]:
            raise BuildError(
                f"{where}: crop '{crop}' differs from the ontology crop of {subject_id}"
            )

        url = _text(record, "source_url", where)
        if url not in pages:
            raise BuildError(f"{where}: source_url '{url}' is not in sources.json")
        source_id = pages[url]
        content_hash = _CONTENT_HASH.fullmatch(_text(record, "content_hash", where))
        if content_hash is None:
            raise BuildError(f"{where}: content_hash must be 'sha256:' and 64 hex")
        if hashes.setdefault(source_id, content_hash[1]) != content_hash[1]:
            raise BuildError(f"{where}: content_hash differs within {url}")
        versions.add(_text(record, "kb_version", where))

        chunks.append(
            {
                "passage_id": passage_id,
                "subject_id": subject_id,
                "crop": crop,
                "section": _choice(record, "section_type", SECTIONS, where),
                "ordinal": int(ordinal[1]),
                "body": _text(record, "text", where),
                "source_id": source_id,
            }
        )

    if not chunks:
        raise BuildError("chunks: the file is empty")
    if len(versions) != 1:
        raise BuildError(f"chunks: mixed kb_version values {sorted(versions)}")
    return chunks, versions.pop(), hashes


def select_passages(chunks: list[dict]) -> tuple[list[dict], int, int]:
    """Returns the passages to ship, and how many were chemical or only notes."""
    passages = []
    excluded = 0
    notes = 0
    for chunk in chunks:
        if chunk["section"] == EXCLUDED_SECTION:
            excluded += 1
        elif chunk["body"].strip() in PLACEHOLDER_NOTES:
            notes += 1
        elif NOTE_MARKER in chunk["body"].lower():
            raise BuildError(
                f"chunk {chunk['passage_id']}: mentions the {NOTE_MARKER} but is not "
                "a known placeholder note; check it before it is shipped or left out"
            )
        else:
            passages.append(chunk)
    passages.sort(
        key=lambda p: (p["subject_id"], p["section"], p["ordinal"], p["passage_id"])
    )
    return passages, excluded, notes


def load_treatments(
    data: bytes, subjects: dict[str, dict]
) -> tuple[list[dict], list[dict]]:
    """Reads the export of export_cloud_treatments.py.

    Returns the rows, and the cloud files they came from with their hashes.
    """
    try:
        document = json.loads(data.decode("utf-8-sig"))
    except ValueError as error:
        raise BuildError(f"treatments: {error}") from error
    document = _mapping(document, "treatments")
    files = document.get("files")
    if not isinstance(files, list) or not files:
        raise BuildError("treatments: 'files' must be a non-empty list")

    rows = []
    for subject_id, entry in sorted(
        _mapping(document.get("diseases"), "treatments 'diseases'").items()
    ):
        if subject_id not in subjects:
            raise BuildError(f"treatments: unknown disease_id '{subject_id}'")
        for ordinal, row in enumerate(_mapping(entry, subject_id)["rows"]):
            where = f"treatment {subject_id} {ordinal + 1}"
            row = _mapping(row, where)
            actives = row.get("actives")
            if not isinstance(actives, list) or not actives:
                raise BuildError(f"{where}: 'actives' must be a non-empty list")
            page = row.get("source_page")
            if page is not None and not isinstance(page, int):
                raise BuildError(f"{where}: 'source_page' must be a number")
            values = {
                column: _optional_text(row, field, where)
                for field, column in TREATMENT_COLUMNS.items()
            }
            if not any(
                values[column]
                for column in ("dilution_per_16l", "rate_single", "rate_low_per_ha")
            ):
                raise BuildError(f"{where}: has no amount")
            rows.append(
                {
                    "subject_id": subject_id,
                    "crop": subjects[subject_id]["crop"],
                    "ordinal": ordinal,
                    "product": _text(row, "chemical_verbatim", where),
                    "actives": json.dumps(actives, ensure_ascii=False),
                    "source_page": page,
                    **values,
                }
            )
    return rows, files


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _write_database(
    path: Path,
    info: dict[str, str],
    sources: list[dict],
    subjects: dict[str, dict],
    passages: list[dict],
    treatments: list[dict],
) -> None:
    ontology_id = next(s["source_id"] for s in sources if s["kind"] == "ontology")
    book_id = next(s["source_id"] for s in sources if s["kind"] == "book")
    ordered = [subjects[key] for key in sorted(subjects)]

    connection = sqlite3.connect(path)
    try:
        try:
            connection.executescript(SCHEMA_PATH.read_text(encoding="utf-8"))
        except (OSError, UnicodeError, sqlite3.Error) as error:
            raise BuildError(f"schema {SCHEMA_PATH}: {error}") from error
        with connection:
            connection.executemany(
                "INSERT INTO pack_info VALUES (?, ?)", sorted(info.items())
            )
            connection.executemany(
                "INSERT INTO source VALUES (:source_id, :title, :publisher, :url, "
                ":version, :sha256, :retrieved_at)",
                sorted(sources, key=lambda s: s["source_id"]),
            )
            connection.executemany(
                "INSERT INTO subject VALUES (:subject_id, :crop, :display_name, "
                ":pathogen, :visual_label, :is_pest, :is_healthy, :has_visual_class)",
                ordered,
            )
            aliases = [
                (subject["subject_id"], alias)
                for subject in ordered
                for alias in subject["aliases"]
            ]
            connection.executemany("INSERT INTO subject_alias VALUES (?, ?)", aliases)
            connection.executemany(
                "INSERT INTO alias_fts (alias_norm, subject_id) VALUES (?, ?)",
                [(alias, subject_id) for subject_id, alias in aliases],
            )
            connection.executemany(
                "INSERT INTO distinction VALUES (?, ?, ?, ?)",
                [
                    (subject["subject_id"], other, text, ontology_id)
                    for subject in ordered
                    for other, text in sorted(subject["distinctions"].items())
                ],
            )
            connection.executemany(
                "INSERT INTO treatment VALUES (:subject_id, :crop, :ordinal, :product, "
                ":actives, :moa_group, :dilution_per_16l, :dilution_or_treatment, "
                ":rate_single, :rate_low_per_ha, :rate_high_per_ha, :interval_days, "
                ":phi_days, :remarks, :source_page, :vector_of, :source_id)",
                [{**row, "source_id": book_id} for row in treatments],
            )
            connection.executemany(
                "INSERT INTO subject_detail VALUES (?, ?, ?, ?)",
                [
                    (subject["subject_id"], field, value, ontology_id)
                    for subject in ordered
                    for field, value in sorted(subject["details"].items())
                ],
            )
            for row_id, passage in enumerate(passages, start=1):
                subject = subjects[passage["subject_id"]]
                body = passage["body"]
                connection.execute(
                    "INSERT INTO passage VALUES (:row_id, :passage_id, :subject_id, "
                    ":crop, :section, :ordinal, :body, :sha256, :source_id)",
                    {**passage, "row_id": row_id, "sha256": _sha256(body.encode())},
                )
                connection.execute(
                    "INSERT INTO passage_fts (rowid, title, aliases, body) "
                    "VALUES (?, ?, ?, ?)",
                    (
                        row_id,
                        subject["display_name"],
                        " ".join(subject["aliases"]),
                        body,
                    ),
                )
        with connection:
            for table in ("passage_fts", "alias_fts"):
                connection.execute(f"INSERT INTO {table}({table}) VALUES ('optimize')")
        connection.execute("VACUUM")
    finally:
        connection.close()


def build_pack(
    *,
    ontology: Path,
    chunks: Path,
    treatments: Path,
    sources: Path,
    out_dir: Path,
    pack_version: str,
    created_at: str,
    source_commit: str,
) -> dict:
    """Validates the inputs, writes the pack and manifest, returns the manifest."""
    if not _SEMVER.fullmatch(pack_version):
        raise BuildError(f"--pack-version '{pack_version}' is not a semantic version")
    timestamp = _TIMESTAMP.fullmatch(created_at)
    if timestamp is None:
        raise BuildError("--created-at must be RFC 3339 UTC ending in Z")
    try:
        datetime.strptime(timestamp[1], "%Y-%m-%dT%H:%M:%S")
    except ValueError as error:
        raise BuildError(f"--created-at is not a real time: {error}") from error
    millis = (timestamp[2] or ".")[1:].ljust(3, "0")
    created_at = f"{timestamp[1]}.{millis}Z"
    if not _COMMIT.fullmatch(source_commit):
        raise BuildError("--source-commit must be 40 lowercase hex characters")
    require_fts5()

    ontology_data = ontology.read_bytes()
    chunks_data = chunks.read_bytes()
    treatments_data = treatments.read_bytes()
    source_list = load_sources(sources.read_bytes())
    subjects = load_ontology(ontology_data)
    all_chunks, kb_version, page_hashes = load_chunks(
        chunks_data, subjects, source_list
    )
    passages, excluded, notes = select_passages(all_chunks)
    rows, cloud_files = load_treatments(treatments_data, subjects)

    used_sources = []
    for source in source_list:
        if source["kind"] == "ontology":
            used = {"version": source_commit, "sha256": _sha256(ontology_data)}
        elif source["kind"] == "book":
            used = {"version": source_commit, "sha256": _sha256(treatments_data)}
        elif source["source_id"] in page_hashes:
            used = {"version": kb_version, "sha256": page_hashes[source["source_id"]]}
        else:
            continue
        used_sources.append({**source, **used})

    reviewed = all(s["review"] == "reviewed" for s in used_sources)
    review_status = "reviewed" if reviewed else "unreviewed"
    confirmed = all(s["rights"] == "confirmed" for s in used_sources)
    info = {
        "packId": PACK_ID,
        "packVersion": pack_version,
        "kbVersion": kb_version,
        "reviewStatus": review_status,
        "schemaVersion": str(SCHEMA_VERSION),
        "createdAt": created_at,
    }

    out_dir.mkdir(parents=True, exist_ok=True)
    # Built aside and moved into place, so a failed build leaves no partial pack.
    with tempfile.TemporaryDirectory(dir=out_dir) as work:
        pack_path = Path(work) / PACK_FILE
        _write_database(pack_path, info, used_sources, subjects, passages, rows)
        pack_data = pack_path.read_bytes()
        manifest = {
            "packId": PACK_ID,
            "packVersion": pack_version,
            "schemaVersion": SCHEMA_VERSION,
            "kbVersion": kb_version,
            "createdAt": created_at,
            "reviewStatus": review_status,
            "rightsStatus": "confirmed" if confirmed else "unconfirmed",
            "coverage": {
                "crops": sorted({s["crop"] for s in subjects.values()}),
                "subjects": len(subjects),
                "visualLabels": sum(
                    s["visual_label"] is not None for s in subjects.values()
                ),
                "passages": len(passages),
                "excludedPassages": excluded,
                "placeholderPassages": notes,
                "treatments": len(rows),
                "treatedSubjects": len({row["subject_id"] for row in rows}),
            },
            "inputs": {
                "repository": SOURCE_REPOSITORY,
                "commit": source_commit,
                "files": sorted(
                    (
                        {"path": path.name, "bytes": len(data), "sha256": _sha256(data)}
                        for path, data in (
                            (ontology, ontology_data),
                            (chunks, chunks_data),
                            (treatments, treatments_data),
                        )
                    ),
                    key=lambda entry: entry["path"],
                )
                + sorted(cloud_files, key=lambda entry: entry["path"]),
            },
            "files": [
                {
                    "path": PACK_FILE,
                    "bytes": len(pack_data),
                    "sha256": _sha256(pack_data),
                }
            ],
        }
        manifest_path = Path(work) / MANIFEST_FILE
        manifest_path.write_bytes(
            (json.dumps(manifest, indent=2, ensure_ascii=False) + "\n").encode()
        )
        os.replace(pack_path, out_dir / PACK_FILE)
        os.replace(manifest_path, out_dir / MANIFEST_FILE)
    return manifest


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    for name in (
        "--ontology",
        "--chunks",
        "--treatments",
        "--sources",
        "--out-dir",
    ):
        parser.add_argument(name, type=Path, required=True)
    parser.add_argument("--pack-version", required=True, help="semantic version")
    parser.add_argument("--created-at", required=True, help="RFC 3339 UTC time")
    parser.add_argument(
        "--source-commit", required=True, help="product-agrovision commit of the inputs"
    )
    arguments = parser.parse_args(argv)
    try:
        manifest = build_pack(**vars(arguments))
    except (BuildError, OSError, UnicodeError, sqlite3.Error) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    print(json.dumps(manifest["coverage"], indent=2))
    print(f"pack sha256 {manifest['files'][0]['sha256']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
