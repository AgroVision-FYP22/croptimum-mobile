"""Tests for the fixed image lists."""

from pathlib import Path

import pytest

from common import label_of, read_list
from make_file_lists import TOTALS, build_lists, scan, split_total

HERE = Path(__file__).resolve().parent.parent
LABELS = [f"class_{number:02d}" for number in range(15)]


def images(count: int) -> dict[str, list[str]]:
    return {label: [f"{n}.jpg" for n in range(count)] for label in LABELS}


def test_splits_a_total_with_the_remainder_first():
    counts = split_total(200, LABELS)

    assert sum(counts.values()) == 200
    assert counts["class_00"] == 14
    assert counts["class_14"] == 13


def test_lists_are_disjoint_and_the_requested_size():
    lists = build_lists(images(60))

    everything = [path for paths in lists.values() for path in paths]
    assert len(everything) == len(set(everything))
    assert {name: len(paths) for name, paths in lists.items()} == TOTALS


def test_lists_do_not_depend_on_folder_order():
    forward = images(60)
    backward = {label: files[::-1] for label, files in forward.items()}

    assert build_lists(forward) == build_lists(backward)


def test_a_different_seed_gives_different_lists():
    assert build_lists(images(60), seed=1) != build_lists(images(60), seed=2)


def test_rejects_a_class_with_too_few_images():
    with pytest.raises(ValueError, match="needs"):
        build_lists(images(10))


def test_scan_reports_a_missing_class_folder(tmp_path):
    with pytest.raises(FileNotFoundError):
        scan(tmp_path, ["class_00"])


def test_scan_keeps_images_only(tmp_path):
    folder = tmp_path / "class_00"
    folder.mkdir()
    for name in ("a.JPG", "b.png", "notes.txt"):
        (folder / name).write_bytes(b"")

    assert sorted(scan(tmp_path, ["class_00"])["class_00"]) == ["a.JPG", "b.png"]


def test_committed_lists_are_balanced_and_disjoint():
    lists = {name: read_list(HERE / "file_lists" / f"{name}.txt") for name in TOTALS}

    everything = [path for paths in lists.values() for path in paths]
    assert len(everything) == len(set(everything))
    for name, paths in lists.items():
        assert len(paths) == TOTALS[name]
        per_class = [label_of(path) for path in paths]
        counts = {label: per_class.count(label) for label in set(per_class)}
        assert len(counts) == 15
        assert max(counts.values()) - min(counts.values()) <= 1
