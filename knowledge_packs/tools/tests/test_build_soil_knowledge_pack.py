import json
import shutil
import sqlite3
from contextlib import closing
from pathlib import Path

import pytest

import build_soil_knowledge_pack as pack

FIXTURES = Path(__file__).parent / "fixtures" / "soil"
COMMIT = "0123456789abcdef0123456789abcdef01234567"


@pytest.fixture
def inputs(tmp_path: Path) -> Path:
    folder = tmp_path / "inputs"
    shutil.copytree(FIXTURES, folder)
    return folder


def build(inputs: Path, out_dir: Path, **overrides) -> dict:
    arguments = {
        "kb": inputs / "kb",
        "selection": inputs / "selection.json",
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


def edit_selection(inputs: Path, change) -> None:
    path = inputs / "selection.json"
    selection = json.loads(path.read_text(encoding="utf-8"))
    change(selection)
    path.write_text(json.dumps(selection), encoding="utf-8")


def edit_page(inputs: Path, relative: str, old: str, new: str) -> None:
    path = inputs / "kb" / relative
    text = path.read_text(encoding="utf-8")
    assert old in text
    path.write_text(text.replace(old, new), encoding="utf-8")


def test_amounts_are_copied_from_the_cells(inputs: Path, tmp_path: Path) -> None:
    out = tmp_path / "out"
    build(inputs, out)
    rows = query(
        out,
        "SELECT stage_ordinal, stage, fertilizer, amount_tenths, soil_test_advised, "
        "cell_text FROM application WHERE schedule_id = 'okra' "
        "ORDER BY stage_ordinal, fertilizer",
    )
    assert rows == [
        (0, "Basal", "mop", None, 0, "–"),
        (0, "Basal", "tsp", 1950, 1, "195*"),
        (0, "Basal", "urea", 500, 0, "50"),
        (1, "Top dressing (2 weeks after planting)", "mop", 255, 0, "25.5"),
        (1, "Top dressing (2 weeks after planting)", "tsp", None, 0, "–"),
        (1, "Top dressing (2 weeks after planting)", "urea", 10500, 0, "1,050"),
    ]


def test_fertilizer_rows_become_stages(inputs: Path, tmp_path: Path) -> None:
    out = tmp_path / "out"
    build(inputs, out)
    rows = query(
        out,
        "SELECT stage, fertilizer, amount_tenths FROM application "
        "WHERE schedule_id = 'maize' ORDER BY stage_ordinal, fertilizer",
    )
    assert rows == [
        ("Basal", "tsp", 1000),
        ("Basal", "urea", 750),
        ("Top-dress, week 4", "tsp", None),
        ("Top-dress, week 4", "urea", 2400),
        ("Late", "mop", None),
        ("Late", "urea", 300),
    ]


def test_age_groups_split_and_skip_totals(inputs: Path, tmp_path: Path) -> None:
    out = tmp_path / "out"
    build(inputs, out)
    schedules = query(
        out,
        "SELECT schedule_id, variety_age_tenths, zones, water FROM schedule "
        "WHERE schedule_id LIKE 'paddy%' ORDER BY ordinal",
    )
    assert schedules == [
        ("paddy-wz-irrigated-30", 30, "wet", "irrigated"),
        ("paddy-wz-irrigated-35", 35, "wet", "irrigated"),
    ]
    # The blank cell stays unknown: no row, not zero and not "not applied".
    zinc = query(
        out,
        "SELECT schedule_id, amount_tenths FROM application "
        "WHERE fertilizer = 'zinc_sulphate' AND stage_ordinal = 0 ORDER BY schedule_id",
    )
    assert zinc == [("paddy-wz-irrigated-30", 50)]


def test_a_blank_cell_fails_unless_the_selection_allows_it(
    inputs: Path, tmp_path: Path
) -> None:
    edit_selection(inputs, lambda s: s["schedules"][2].pop("blankMeansUnknown"))
    with pytest.raises(pack.BuildError, match="blank"):
        build(inputs, tmp_path / "out")


def test_a_cell_that_is_not_an_amount_fails(inputs: Path, tmp_path: Path) -> None:
    edit_page(inputs, "07-crops/okra.md", "| Basal | 50 |", "| Basal | about 50 |")
    with pytest.raises(pack.BuildError, match="not an amount"):
        build(inputs, tmp_path / "out")


def test_an_unexplained_footnote_fails(inputs: Path, tmp_path: Path) -> None:
    edit_selection(inputs, lambda s: s["schedules"][0].pop("asteriskMeansSoilTest"))
    with pytest.raises(pack.BuildError, match="footnote"):
        build(inputs, tmp_path / "out")


def test_a_column_in_the_wrong_unit_fails(inputs: Path, tmp_path: Path) -> None:
    edit_selection(inputs, lambda s: s["schedules"][0].update(unit="g_plant"))
    with pytest.raises(pack.BuildError, match="not in g_plant"):
        build(inputs, tmp_path / "out")


def test_ph_range_comes_from_a_quote_in_the_page(inputs: Path, tmp_path: Path) -> None:
    out = tmp_path / "out"
    build(inputs, out)
    assert query(
        out,
        "SELECT ph_min_tenths, ph_max_tenths, ph_quote FROM crop WHERE crop_id='okra'",
    ) == [(55, 68, "best range 5.5–6.8")]
    edit_selection(
        inputs, lambda s: s["crops"]["okra"].update(ph=["07-crops/okra.md", "pH 9"])
    )
    with pytest.raises(pack.BuildError, match="pH quote is not in"):
        build(inputs, tmp_path / "again")


def test_aliases_are_normalised(inputs: Path, tmp_path: Path) -> None:
    out = tmp_path / "out"
    build(inputs, out)
    assert ("ladies fingers", "okra") in query(out, "SELECT * FROM crop_alias")


def test_lime_rows(inputs: Path, tmp_path: Path) -> None:
    out = tmp_path / "out"
    build(inputs, out)
    assert query(
        out, "SELECT ph_tenths, texture, kg_ha FROM lime_rate ORDER BY 1, 2"
    ) == [
        (50, "clay_loam", 6450),
        (50, "loam", 6000),
        (50, "sandy_loam", 5550),
        (62, "clay_loam", 1050),
        (62, "loam", 850),
        (62, "sandy_loam", 650),
    ]


def test_passages_leave_out_schedules_tables_and_unverified_text(
    inputs: Path, tmp_path: Path
) -> None:
    out = tmp_path / "out"
    build(inputs, out)
    bodies = " ".join(body for (body,) in query(out, "SELECT body FROM passage"))
    assert "compost" in bodies
    assert "999" not in bodies
    assert "1,050" not in bodies
    assert "| Basal" not in bodies
    hits = query(
        out,
        "SELECT p.heading FROM passage_fts f JOIN passage p ON p.row_id = f.rowid "
        "WHERE passage_fts MATCH 'composting'",
    )
    assert hits == [
        ("Okra — Fertilizer Recommendation > Organic matter / manure guidance",)
    ]


def test_sources_record_page_url_and_snapshot(inputs: Path, tmp_path: Path) -> None:
    out = tmp_path / "out"
    build(inputs, out)
    rows = query(
        out, "SELECT url, snapshot_date FROM source WHERE source_id = 'kb:okra'"
    )
    assert rows == [("https://doa.gov.lk/test-okra/", "2026-01-02")]


def test_the_build_repeats_byte_for_byte(inputs: Path, tmp_path: Path) -> None:
    first = build(inputs, tmp_path / "a")
    second = build(inputs, tmp_path / "b")
    assert first["files"] == second["files"]
    assert first["coverage"]["schedules"] == 4


def test_bad_arguments_fail(inputs: Path, tmp_path: Path) -> None:
    with pytest.raises(pack.BuildError, match="semantic"):
        build(inputs, tmp_path / "out", pack_version="1")
    with pytest.raises(pack.BuildError, match="commit"):
        build(inputs, tmp_path / "out", source_commit="abc")
