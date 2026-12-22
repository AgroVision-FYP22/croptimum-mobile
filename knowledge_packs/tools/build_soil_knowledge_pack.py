"""Builds the offline soil knowledge pack from the cloud soil knowledge base.

The selection file says what each Department of Agriculture fertilizer table
means (crop, zone, water regime, ...). It holds no amounts: every amount in the
pack is copied from a table cell, and a cell that is neither a number nor a
"not applied" mark fails the build. The same inputs and arguments give
byte-identical output on one SQLite version.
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
from dataclasses import dataclass
from pathlib import Path

PACK_ID = "croptimum.soil.knowledge"
SCHEMA_VERSION = 1
PACK_FILE = "soil_knowledge.sqlite"
MANIFEST_FILE = "manifest.json"
SOURCE_REPOSITORY = "product-agrovision"
SCHEMA_PATH = Path(__file__).resolve().parents[1] / "schema" / "soil_knowledge_v1.sql"

ZONES = ("wet", "intermediate", "dry")
WATER = ("irrigated", "rainfed")
CROPPING = ("upland", "rice_based")
HABITS = ("pole", "bush")
UNITS = ("kg_ha", "g_plant")
LAYOUTS = ("stage_rows", "fertilizer_rows", "long_rows", "age_groups")

# Header or row names of the fertilizer products the pack carries. Nutrient
# columns (N, P2O5, K2O, MgO) are left out: they restate the products.
FERTILIZERS = (
    ("urea", re.compile(r"(?i)^\s*urea\b")),
    ("tsp", re.compile(r"(?i)^\s*(t\.?s\.?p|triple\s*super\s*phosphate|phosphate)")),
    ("mop", re.compile(r"(?i)^\s*(m\.?o\.?p|muriate|murate)")),
    ("zinc_sulphate", re.compile(r"(?i)^\s*zinc\s*sulph")),
    ("kieserite", re.compile(r"(?i)^\s*kieserite")),
)

BLANK = re.compile(r"^\(blank\b")
NOT_APPLIED = re.compile(
    r'^(?:[\u2013\u2014-]|none specified \("[\u2013\u2014-]"\)|not applied)$'
)
AMOUNT = re.compile(r"^(\d{1,3}(?:,\d{3})*|\d+)(?:\.(\d))?(\*)?(?:\s*(?:kg/ha|g))?$")
RANGE = re.compile(r"(\d+(?:\.\d)?)\s*[\u2013-]\s*(\d+(?:\.\d)?)")
AGE = re.compile(r"^(\d+(?:\.\d)?)\s*month$")
FETCHED = re.compile(r"\*\*Fetched:\*\*\s*([0-9]{4}-[0-9]{2}-[0-9]{2})")
DOA_URL = re.compile(r"https?://doa\.gov\.lk/[^\s)*`,]+")
ANY_URL = re.compile(r"https?://[^\s)*`,]+")
_SEMVER = re.compile(r"(0|[1-9]\d*)(\.(0|[1-9]\d*)){2}(-[0-9A-Za-z.-]+)?")
_TIMESTAMP = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-5][0-9]Z")
_COMMIT = re.compile(r"[0-9a-f]{40}")

# The longest passage stored, in characters. Longer sections are split on
# paragraph breaks.
MAX_PASSAGE_CHARS = 1200


class BuildError(Exception):
    """An input is wrong; the message says which and why."""


def nfc(text: str) -> str:
    return unicodedata.normalize("NFC", text)


def normalize_alias(text: str) -> str:
    """NFC, lowercase, trimmed, whitespace collapsed. The Dart reader must match."""
    return " ".join(nfc(text).lower().split())


def plain(text: str) -> str:
    """Markdown emphasis removed, whitespace collapsed."""
    return " ".join(text.replace("**", "").replace("`", "").split())


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


# --- Markdown -------------------------------------------------------------


@dataclass(frozen=True)
class Table:
    heading: str
    header: list[str]
    rows: list[list[str]]


def _cells(line: str) -> list[str]:
    return [cell.strip() for cell in line.strip().strip("|").split("|")]


def parse_tables(text: str) -> list[Table]:
    """Every pipe table in a page, in order, with the heading above it."""
    lines = text.split("\n")
    tables: list[Table] = []
    heading = ""
    index = 0
    while index < len(lines):
        line = lines[index]
        if line.startswith("#"):
            heading = line.lstrip("#").strip()
        separator = lines[index + 1] if index + 1 < len(lines) else ""
        if line.startswith("|") and re.fullmatch(r"\|[\s\-:|]+\|", separator.strip()):
            header = _cells(line)
            rows = []
            index += 2
            while index < len(lines) and lines[index].startswith("|"):
                row = _cells(lines[index])
                if len(row) != len(header):
                    raise BuildError(
                        f"table under '{heading}': a row has the wrong width"
                    )
                rows.append(row)
                index += 1
            tables.append(Table(heading, header, rows))
            continue
        index += 1
    return tables


def parse_sections(text: str) -> list[tuple[str, str]]:
    """(heading path, body) for each section with text, in page order."""
    sections: list[tuple[str, str]] = []
    path: list[str] = []
    body: list[str] = []

    def flush() -> None:
        content = "\n".join(body).strip()
        if content and path:
            sections.append((" > ".join(path), content))
        body.clear()

    for line in text.split("\n"):
        match = re.match(r"^(#{1,6})\s+(.*)$", line)
        if match:
            flush()
            level = len(match.group(1))
            path[:] = path[: level - 1] + [plain(match.group(2))]
            continue
        body.append(line)
    flush()
    return sections


def split_passage(body: str) -> list[str]:
    paragraphs = [plain(p) for p in re.split(r"\n\s*\n", body) if plain(p)]
    out: list[str] = []
    current = ""
    for paragraph in paragraphs:
        if current and len(current) + 1 + len(paragraph) > MAX_PASSAGE_CHARS:
            out.append(current)
            current = ""
        current = f"{current} {paragraph}".strip()
        while len(current) > MAX_PASSAGE_CHARS:
            cut = current.rfind(" ", 0, MAX_PASSAGE_CHARS)
            cut = cut if cut > 0 else MAX_PASSAGE_CHARS
            out.append(current[:cut])
            current = current[cut:].strip()
    if current:
        out.append(current)
    return out


# --- Cells -----------------------------------------------------------------


class BlankCell(Exception):
    """The published cell is blank: the amount is unknown, not "not applied"."""


def parse_amount(
    cell: str, where: str, asterisk_means_soil_test: bool
) -> tuple[int | None, bool]:
    """(amount in tenths or None for "not applied", soil test advised)."""
    text = cell.replace("**", "").strip()
    if BLANK.match(text):
        raise BlankCell(where)
    if NOT_APPLIED.match(text):
        return None, False
    match = AMOUNT.match(text)
    if not match:
        raise BuildError(f"{where}: '{cell}' is not an amount or a 'not applied' mark")
    if match.group(3) and not asterisk_means_soil_test:
        raise BuildError(
            f"{where}: '{cell}' has a footnote mark the selection does not explain"
        )
    whole = int(match.group(1).replace(",", ""))
    tenths = whole * 10 + int(match.group(2) or 0)
    if tenths <= 0:
        raise BuildError(f"{where}: '{cell}' is zero; use the 'not applied' mark")
    return tenths, bool(match.group(3))


def fertilizer_of(name: str) -> str | None:
    for key, pattern in FERTILIZERS:
        if pattern.match(name.replace("**", "")):
            return key
    return None


def _unit_of_header(header: str) -> str | None:
    if "kg/ha" in header.lower():
        return "kg_ha"
    if re.search(r"\(g\)", header):
        return "g_plant"
    return None


# --- Selection ---------------------------------------------------------------


def _require(record: dict, key: str, kind: type, where: str):
    value = record.get(key)
    if not isinstance(value, kind) or (isinstance(value, (str, list)) and not value):
        raise BuildError(f"{where}: '{key}' must be a non-empty {kind.__name__}")
    return value


def _choice_list(
    record: dict, key: str, allowed: tuple, where: str
) -> list[str] | None:
    value = record.get(key)
    if value is None:
        return None
    if not isinstance(value, list) or not value or any(v not in allowed for v in value):
        raise BuildError(f"{where}: '{key}' must list values from {allowed}")
    return value


def _choice(record: dict, key: str, allowed: tuple, where: str) -> str | None:
    value = record.get(key)
    if value is not None and value not in allowed:
        raise BuildError(f"{where}: '{key}' must be one of {allowed}")
    return value


class KnowledgeBase:
    """Reads pages from the knowledge-base folder and remembers their hashes."""

    def __init__(self, root: Path) -> None:
        if not root.is_dir():
            raise BuildError(f"knowledge base folder not found: {root}")
        self.root = root
        self.read: dict[str, bytes] = {}

    def text(self, relative: str) -> str:
        if relative not in self.read:
            path = (self.root / relative).resolve()
            if self.root.resolve() not in path.parents:
                raise BuildError(f"{relative}: outside the knowledge base")
            try:
                self.read[relative] = path.read_bytes()
            except OSError as error:
                raise BuildError(f"{relative}: {error.strerror}") from error
        try:
            return nfc(self.read[relative].decode("utf-8"))
        except UnicodeDecodeError as error:
            raise BuildError(f"{relative}: not UTF-8") from error

    def pages(self) -> list[str]:
        return sorted(
            str(path.relative_to(self.root)).replace(os.sep, "/")
            for path in self.root.rglob("*.md")
        )


def source_id_of(relative: str) -> str:
    stem = Path(relative).stem.lower()
    return "kb:" + re.sub(r"[^a-z0-9]+", "-", stem).strip("-")


def page_source(kb: KnowledgeBase, relative: str, publisher: str) -> dict:
    text = kb.text(relative)
    title_line = next(
        (line for line in text.split("\n") if line.startswith("# ")), None
    )
    if title_line is None:
        raise BuildError(f"{relative}: the page has no title line")
    fetched = FETCHED.search(text)
    url = DOA_URL.search(text) or ANY_URL.search(text)
    return {
        "source_id": source_id_of(relative),
        "title": plain(title_line[2:]),
        "publisher": publisher,
        "url": url.group(0).rstrip(".") if url else f"urn:croptimum:soil-kb:{relative}",
        "snapshot_date": fetched.group(1) if fetched else "unknown",
        "sha256": _sha256(kb.read[relative]),
    }


def _table(kb: KnowledgeBase, part: dict, where: str) -> Table:
    relative = _require(part, "file", str, where)
    index = part.get("table")
    tables = parse_tables(kb.text(relative))
    if not isinstance(index, int) or not 0 <= index < len(tables):
        raise BuildError(f"{where}: {relative} has no table {index}")
    return tables[index]


def _applications_stage_rows(
    table: Table,
    unit: str,
    asterisk: bool,
    where: str,
    stage_column: int = 0,
    blank_ok: bool = False,
) -> list[tuple[str, list[tuple[str, int | None, bool, str]]]]:
    columns = []
    for position, header in enumerate(table.header):
        key = fertilizer_of(header)
        if key is None:
            continue
        if _unit_of_header(header) != unit:
            raise BuildError(f"{where}: column '{header}' is not in {unit}")
        columns.append((position, key))
    if not columns:
        raise BuildError(f"{where}: no fertilizer columns")
    stages = []
    for row in table.rows:
        label = plain(row[stage_column])
        cells = []
        for position, key in columns:
            try:
                amount, advised = parse_amount(
                    row[position], f"{where} '{label}'", asterisk
                )
            except BlankCell as error:
                if not blank_ok:
                    raise BuildError(f"{error}: the published cell is blank") from None
                continue
            cells.append((key, amount, advised, plain(row[position])))
        stages.append((label, cells))
    return stages


def _applications_fertilizer_rows(
    table: Table, part: dict, unit: str, asterisk: bool, where: str
) -> list[tuple[str, list[tuple[str, int | None, bool, str]]]]:
    rows = table.rows
    picked = part.get("rows")
    if picked is not None:
        if not isinstance(picked, list) or any(not 0 <= i < len(rows) for i in picked):
            raise BuildError(f"{where}: 'rows' must index the table")
        rows = [rows[i] for i in picked]
    stage = part.get("stage")
    if stage is not None:
        column = _require(part, "rateColumn", int, where)
        stage_columns = [(column, stage)]
    else:
        stage_columns = []
        for position, header in enumerate(table.header[1:], start=1):
            if _unit_of_header(header) != unit:
                raise BuildError(f"{where}: column '{header}' is not in {unit}")
            stage_columns.append(
                (position, plain(re.sub(r"\s*\((?:kg/ha|g)\)", "", header)))
            )
    stages = []
    for position, label in stage_columns:
        cells = []
        for row in rows:
            key = fertilizer_of(row[0])
            if key is None:
                raise BuildError(f"{where}: '{row[0]}' is not a known fertilizer")
            if (
                stage is not None
                and unit == "kg_ha"
                and "kg/ha" not in row[position]
                and not NOT_APPLIED.match(row[position].strip())
            ):
                raise BuildError(f"{where}: '{row[position]}' does not state kg/ha")
            amount, advised = parse_amount(
                row[position], f"{where} '{label}'", asterisk
            )
            cells.append((key, amount, advised, plain(row[position])))
        stages.append((label, cells))
    return stages


def _applications_long_rows(
    table: Table, unit: str, asterisk: bool, where: str
) -> list[tuple[str, list[tuple[str, int | None, bool, str]]]]:
    if [plain(h).lower() for h in table.header] != ["stage", "fertilizer", "rate"]:
        raise BuildError(f"{where}: expected the columns Stage | Fertilizer | Rate")
    stages: list[tuple[str, list]] = []
    keys: list[str] = []
    for row in table.rows:
        label = plain(row[0])
        key = label.split("(")[0].strip().lower()
        fertilizer = fertilizer_of(row[1])
        if fertilizer is None:
            raise BuildError(f"{where}: '{row[1]}' is not a known fertilizer")
        if unit == "kg_ha" and "kg/ha" not in row[2]:
            raise BuildError(f"{where}: '{row[2]}' does not state kg/ha")
        amount, advised = parse_amount(row[2], f"{where} '{label}'", asterisk)
        if not keys or keys[-1] != key:
            keys.append(key)
            stages.append((label, []))
        stages[-1][1].append((fertilizer, amount, advised, plain(row[2])))
    return stages


def _age_groups(
    table: Table, unit: str, where: str, blank_ok: bool
) -> list[tuple[int, list]]:
    if [plain(h).lower() for h in table.header[:2]] != ["age group", "timing"]:
        raise BuildError(f"{where}: expected Age group | Timing first")
    groups: dict[int, list[list[str]]] = {}
    for row in table.rows:
        group = plain(row[0])
        if "total" in group.lower():
            continue
        match = AGE.match(group)
        if not match:
            raise BuildError(f"{where}: '{group}' is not a variety age")
        tenths = round(float(match.group(1)) * 10)
        groups.setdefault(tenths, []).append(row)
    result = []
    for tenths, rows in groups.items():
        sub = Table(table.heading, table.header, rows)
        result.append(
            (
                tenths,
                _applications_stage_rows(
                    sub, unit, False, where, stage_column=1, blank_ok=blank_ok
                ),
            )
        )
    return result


def load_selection(data: bytes) -> dict:
    try:
        selection = json.loads(data)
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise BuildError(f"selection: {error}") from error
    if not isinstance(selection, dict):
        raise BuildError("selection: expected an object")
    for key in ("crops", "schedules", "lime"):
        if key not in selection:
            raise BuildError(f"selection: '{key}' is missing")
    return selection


def build_contents(kb: KnowledgeBase, selection: dict, publisher: str) -> dict:
    """Everything the pack holds, checked, in a stable order."""
    sources: dict[str, dict] = {}

    def cite(relative: str) -> str:
        source = page_source(kb, relative, publisher)
        sources.setdefault(source["source_id"], source)
        return source["source_id"]

    crops = []
    aliases: set[tuple[str, str]] = set()
    for crop_id, record in sorted(selection["crops"].items()):
        where = f"crop {crop_id}"
        if not re.fullmatch(r"[a-z][a-z_]*", crop_id):
            raise BuildError(f"{where}: crop ids are lowercase words joined by '_'")
        row = {
            "crop_id": crop_id,
            "display_name": _require(record, "name", str, where),
            "ph_min_tenths": None,
            "ph_max_tenths": None,
            "ph_quote": None,
            "ph_source_id": None,
        }
        if "ph" in record:
            relative, quote = record["ph"]
            if plain(quote) not in plain(kb.text(relative)):
                raise BuildError(f"{where}: the pH quote is not in {relative}")
            match = RANGE.search(quote)
            if not match:
                raise BuildError(f"{where}: the pH quote has no range")
            low, high = (round(float(match.group(i)) * 10) for i in (1, 2))
            if not 30 <= low <= high <= 90:
                raise BuildError(
                    f"{where}: pH range {low / 10}-{high / 10} is implausible"
                )
            row.update(
                ph_min_tenths=low,
                ph_max_tenths=high,
                ph_quote=plain(quote),
                ph_source_id=cite(relative),
            )
        crops.append(row)
        names = [record["name"], *_require(record, "aliases", list, where)]
        aliases.update((normalize_alias(name), crop_id) for name in names)

    crop_ids = {crop["crop_id"] for crop in crops}
    schedules = []
    applications = []
    schedule_crops = []
    seen_ids: set[str] = set()
    for ordinal, record in enumerate(selection["schedules"]):
        base_id = _require(record, "id", str, f"schedule {ordinal}")
        where = f"schedule {base_id}"
        unit = _choice(record, "unit", UNITS, where)
        if unit is None:
            raise BuildError(f"{where}: 'unit' is missing")
        for crop_id in _require(record, "crops", list, where):
            if crop_id not in crop_ids:
                raise BuildError(f"{where}: unknown crop '{crop_id}'")
        asterisk = bool(record.get("asteriskMeansSoilTest", False))
        common = {
            "label": _require(record, "label", str, where),
            "unit": unit,
            "zones": _join(_choice_list(record, "zones", ZONES, where)),
            "water": _choice(record, "water", WATER, where),
            "cropping": _choice(record, "cropping", CROPPING, where),
            "districts": _join(record.get("districts")),
            "excluded_districts": _join(record.get("excludedDistricts")),
            "growth_habit": _choice(record, "growthHabit", HABITS, where),
            "note": record.get("note"),
        }
        parts = _require(record, "parts", list, where)
        variants: list[tuple[str, int | None, list, str, str]] = []
        if parts[0].get("layout") == "age_groups":
            if len(parts) != 1:
                raise BuildError(f"{where}: an age-group table stands alone")
            table = _table(kb, parts[0], where)
            source_id = cite(parts[0]["file"])
            locator = f"{parts[0]['file']}#table{parts[0]['table']}"
            for tenths, stages in _age_groups(
                table, unit, where, bool(record.get("blankMeansUnknown"))
            ):
                months = f"{tenths // 10}" if tenths % 10 == 0 else f"{tenths / 10}"
                variants.append(
                    (
                        f"{base_id}-{tenths}",
                        tenths,
                        stages,
                        source_id,
                        f"{locator}/{months}-month",
                    )
                )
        else:
            stages = []
            files = set()
            locators = []
            for part in parts:
                layout = part.get("layout")
                if layout not in LAYOUTS or layout == "age_groups":
                    raise BuildError(f"{where}: layout must be one of {LAYOUTS[:3]}")
                table = _table(kb, part, where)
                files.add(part["file"])
                locators.append(f"table{part['table']}")
                if layout == "stage_rows":
                    stages += _applications_stage_rows(table, unit, asterisk, where)
                elif layout == "fertilizer_rows":
                    stages += _applications_fertilizer_rows(
                        table, part, unit, asterisk, where
                    )
                else:
                    stages += _applications_long_rows(table, unit, asterisk, where)
            if len(files) != 1:
                raise BuildError(f"{where}: all parts must come from one page")
            relative = files.pop()
            variants.append(
                (
                    base_id,
                    None,
                    stages,
                    cite(relative),
                    f"{relative}#{'+'.join(locators)}",
                )
            )
        for schedule_id, tenths, stages, source_id, locator in variants:
            if schedule_id in seen_ids:
                raise BuildError(f"{where}: schedule id {schedule_id} repeats")
            seen_ids.add(schedule_id)
            if not stages or not any(
                a is not None for _, cells in stages for _, a, _, _ in cells
            ):
                raise BuildError(f"{where}: the schedule has no amounts")
            schedules.append(
                {
                    **common,
                    "schedule_id": schedule_id,
                    "ordinal": len(schedules),
                    "source_id": source_id,
                    "locator": locator,
                    "variety_age_tenths": tenths,
                }
            )
            schedule_crops += [(schedule_id, crop_id) for crop_id in record["crops"]]
            for stage_ordinal, (stage, cells) in enumerate(stages):
                for fertilizer, amount, advised, text in cells:
                    applications.append(
                        (
                            schedule_id,
                            stage_ordinal,
                            stage,
                            fertilizer,
                            amount,
                            int(advised),
                            text,
                        )
                    )

    lime = selection["lime"]
    table = _table(kb, lime, "lime")
    expected = [
        "starting soil ph",
        "sandy loam (kg/ha)",
        "loam (kg/ha)",
        "clay loam (kg/ha)",
    ]
    if [plain(h).lower() for h in table.header] != expected:
        raise BuildError("lime: unexpected columns")
    lime_page = page_source(kb, lime["file"], lime["publisher"])
    lime_source = {
        **lime_page,
        "source_id": "fao-fpnb16-table38",
        "title": lime["sourceTitle"],
        "url": lime["url"],
    }
    sources[lime_source["source_id"]] = lime_source
    lime_rows = []
    for row in table.rows:
        ph = round(float(plain(row[0])) * 10)
        for position, texture in ((1, "sandy_loam"), (2, "loam"), (3, "clay_loam")):
            amount, _ = parse_amount(row[position], f"lime pH {row[0]}", False)
            if amount is None or amount % 10:
                raise BuildError(f"lime pH {row[0]}: expected whole kg/ha")
            lime_rows.append((ph, texture, amount // 10, lime_source["source_id"]))

    passages = []
    rules = selection.get("passages", {}).get("exclude", [])
    excluded = 0
    for relative in kb.pages():
        source_id = cite(relative)
        for ordinal, (heading, body) in enumerate(parse_sections(kb.text(relative))):
            if _excluded(relative, heading, rules):
                excluded += 1
                continue
            for part, text in enumerate(split_passage(_strip_tables(body))):
                passages.append(
                    {
                        "source_id": source_id,
                        "heading": heading,
                        "ordinal": ordinal * 100 + part,
                        "body": text,
                    }
                )

    return {
        "sources": [sources[key] for key in sorted(sources)],
        "crops": crops,
        "aliases": sorted(aliases),
        "schedules": schedules,
        "schedule_crops": sorted(schedule_crops),
        "applications": applications,
        "lime": sorted(lime_rows),
        "passages": passages,
        "excluded_sections": excluded,
    }


def _join(values: list[str] | None) -> str | None:
    if values is None:
        return None
    if any(not isinstance(v, str) or "," in v or not v for v in values):
        raise BuildError(f"list values must be text without commas: {values}")
    return ",".join(values)


def _excluded(relative: str, heading: str, rules: list[dict]) -> bool:
    for rule in rules:
        if "file" in rule and rule["file"] != relative:
            continue
        if "filePattern" in rule and not re.search(rule["filePattern"], relative):
            continue
        if re.search(rule["headingPattern"], heading.split(" > ")[-1]):
            return True
        if re.search(rule["headingPattern"], heading):
            return True
    return False


def _strip_tables(body: str) -> str:
    """Tables are kept out of passages: amounts are served only from schedules."""
    return "\n".join(
        line for line in body.split("\n") if not line.lstrip().startswith("|")
    )


# --- Writing ---------------------------------------------------------------


def require_fts5() -> None:
    connection = sqlite3.connect(":memory:")
    try:
        connection.execute("CREATE VIRTUAL TABLE probe USING fts5(x)")
    except sqlite3.OperationalError as error:
        raise BuildError("this Python's sqlite3 module has no FTS5 support") from error
    finally:
        connection.close()


def _write_database(path: Path, info: dict[str, str], contents: dict) -> None:
    connection = sqlite3.connect(path)
    try:
        connection.executescript(SCHEMA_PATH.read_text(encoding="utf-8"))
        with connection:
            connection.executemany(
                "INSERT INTO pack_info VALUES (?, ?)", sorted(info.items())
            )
            connection.executemany(
                "INSERT INTO source VALUES (:source_id, :title, :publisher, :url, "
                ":snapshot_date, :sha256)",
                contents["sources"],
            )
            connection.executemany(
                "INSERT INTO crop VALUES (:crop_id, :display_name, :ph_min_tenths, "
                ":ph_max_tenths, :ph_quote, :ph_source_id)",
                contents["crops"],
            )
            connection.executemany(
                "INSERT INTO crop_alias VALUES (?, ?)", contents["aliases"]
            )
            connection.executemany(
                "INSERT INTO schedule VALUES (:schedule_id, :ordinal, :label, :unit, "
                ":source_id, :locator, :zones, :water, :cropping, :districts, "
                ":excluded_districts, :growth_habit, :variety_age_tenths, :note)",
                contents["schedules"],
            )
            connection.executemany(
                "INSERT INTO schedule_crop VALUES (?, ?)", contents["schedule_crops"]
            )
            connection.executemany(
                "INSERT INTO application VALUES (?, ?, ?, ?, ?, ?, ?)",
                contents["applications"],
            )
            connection.executemany(
                "INSERT INTO lime_rate VALUES (?, ?, ?, ?)", contents["lime"]
            )
            for row_id, passage in enumerate(contents["passages"], start=1):
                body = passage["body"]
                connection.execute(
                    "INSERT INTO passage VALUES (?, ?, ?, ?, ?, ?)",
                    (
                        row_id,
                        passage["source_id"],
                        passage["heading"],
                        passage["ordinal"],
                        body,
                        _sha256(body.encode()),
                    ),
                )
                connection.execute(
                    "INSERT INTO passage_fts (rowid, heading, body) VALUES (?, ?, ?)",
                    (row_id, passage["heading"], body),
                )
        with connection:
            connection.execute(
                "INSERT INTO passage_fts(passage_fts) VALUES ('optimize')"
            )
        connection.execute("VACUUM")
    finally:
        connection.close()


def build_pack(
    *,
    kb: Path,
    selection: Path,
    sources: Path,
    out_dir: Path,
    pack_version: str,
    created_at: str,
    source_commit: str,
) -> dict:
    """Validates the inputs, writes the pack and manifest, returns the manifest."""
    if not _SEMVER.fullmatch(pack_version):
        raise BuildError(f"pack version '{pack_version}' is not semantic")
    if not _TIMESTAMP.fullmatch(created_at):
        raise BuildError(f"created-at '{created_at}' is not a UTC timestamp")
    if not _COMMIT.fullmatch(source_commit):
        raise BuildError("source-commit must be a full 40-character commit hash")
    require_fts5()

    selection_bytes = selection.read_bytes()
    sources_bytes = sources.read_bytes()
    try:
        defaults = json.loads(sources_bytes)["defaults"]
    except (KeyError, json.JSONDecodeError) as error:
        raise BuildError(f"sources: {error}") from error
    base = KnowledgeBase(kb)
    contents = build_contents(
        base, load_selection(selection_bytes), defaults["publisher"]
    )

    info = {
        "packId": PACK_ID,
        "schemaVersion": str(SCHEMA_VERSION),
        "packVersion": pack_version,
        "kbVersion": source_commit[:12],
        "reviewStatus": defaults["reviewStatus"],
        "createdAt": created_at,
    }
    out_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out_dir) as work:
        pack_path = Path(work) / PACK_FILE
        _write_database(pack_path, info, contents)
        data = pack_path.read_bytes()
        crops_with_schedules = sorted({crop for _, crop in contents["schedule_crops"]})
        manifest = {
            "packId": PACK_ID,
            "schemaVersion": SCHEMA_VERSION,
            "packVersion": pack_version,
            "kbVersion": info["kbVersion"],
            "reviewStatus": defaults["reviewStatus"],
            "rightsStatus": defaults["rightsStatus"],
            "createdAt": created_at,
            "files": [{"path": PACK_FILE, "bytes": len(data), "sha256": _sha256(data)}],
            "coverage": {
                "crops": len(contents["crops"]),
                "cropsWithSchedules": crops_with_schedules,
                "schedules": len(contents["schedules"]),
                "applications": len(contents["applications"]),
                "limeRows": len(contents["lime"]),
                "passages": len(contents["passages"]),
                "excludedSections": contents["excluded_sections"],
            },
            "inputs": {
                "repository": SOURCE_REPOSITORY,
                "commit": source_commit,
                "selectionSha256": _sha256(selection_bytes),
                "sourcesSha256": _sha256(sources_bytes),
                "pages": {
                    key: _sha256(value) for key, value in sorted(base.read.items())
                },
            },
        }
        manifest_path = Path(work) / MANIFEST_FILE
        manifest_path.write_bytes(
            (json.dumps(manifest, indent=2, ensure_ascii=False) + "\n").encode()
        )
        os.replace(pack_path, out_dir / PACK_FILE)
        os.replace(manifest_path, out_dir / MANIFEST_FILE)
    return manifest


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument(
        "--kb", type=Path, required=True, help="the knowledge_base folder"
    )
    parser.add_argument("--selection", type=Path, required=True)
    parser.add_argument("--sources", type=Path, required=True)
    parser.add_argument("--out-dir", type=Path, required=True)
    parser.add_argument("--pack-version", required=True)
    parser.add_argument("--created-at", required=True)
    parser.add_argument("--source-commit", required=True)
    arguments = parser.parse_args(argv)
    try:
        manifest = build_pack(**vars(arguments))
    except BuildError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    print(json.dumps(manifest["coverage"], indent=2))
    print(f"pack sha256 {manifest['files'][0]['sha256']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
