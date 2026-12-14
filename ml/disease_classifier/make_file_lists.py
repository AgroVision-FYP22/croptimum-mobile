"""Write the fixed, seeded and disjoint image lists used by M07."""

from __future__ import annotations

import argparse
import random
from pathlib import Path

from common import IMAGE_SUFFIXES, load_visual_crops

SEED = 20261214
# Total images over all classes, in the order they are drawn from each class.
TOTALS = {"preprocess_check": 20, "representative": 200, "holdout": 600}


def split_total(total: int, labels: list[str]) -> dict[str, int]:
    """Share `total` over sorted labels; the first ones take the remainder."""
    base, remainder = divmod(total, len(labels))
    return {
        label: base + (1 if position < remainder else 0)
        for position, label in enumerate(sorted(labels))
    }


def build_lists(
    images_by_label: dict[str, list[str]],
    totals: dict[str, int] = TOTALS,
    seed: int = SEED,
) -> dict[str, list[str]]:
    """Draw each list from a per-class shuffle; no image is in two lists."""
    labels = sorted(images_by_label)
    counts = {name: split_total(total, labels) for name, total in totals.items()}
    lists: dict[str, list[str]] = {name: [] for name in totals}
    for label in labels:
        files = sorted(images_by_label[label])
        random.Random(f"{seed}:{label}").shuffle(files)
        needed = sum(counts[name][label] for name in totals)
        if len(files) < needed:
            raise ValueError(f"{label}: needs {needed} images, has {len(files)}")
        start = 0
        for name in totals:
            end = start + counts[name][label]
            lists[name].extend(f"{label}/{file}" for file in files[start:end])
            start = end
    return {name: sorted(paths) for name, paths in lists.items()}


def scan(dataset_root: Path, labels: list[str]) -> dict[str, list[str]]:
    """Image file names in each `<dataset_root>/<label>` folder."""
    images: dict[str, list[str]] = {}
    for label in labels:
        folder = dataset_root / label
        if not folder.is_dir():
            raise FileNotFoundError(f"class folder not found: {folder}")
        images[label] = [
            entry.name
            for entry in folder.iterdir()
            if entry.suffix.lower() in IMAGE_SUFFIXES
        ]
    return images


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dataset-root", type=Path, required=True)
    parser.add_argument("--ontology", type=Path, required=True)
    parser.add_argument("--out-dir", type=Path, required=True)
    parser.add_argument("--seed", type=int, default=SEED)
    args = parser.parse_args()

    labels = list(load_visual_crops(args.ontology))
    lists = build_lists(scan(args.dataset_root, labels), seed=args.seed)

    args.out_dir.mkdir(parents=True, exist_ok=True)
    for name, paths in lists.items():
        header = f"# {name}: {len(paths)} PlantVillage images, seed {args.seed}\n"
        content = header + "".join(f"{path}\n" for path in paths)
        (args.out_dir / f"{name}.txt").write_text(
            content, encoding="utf-8", newline="\n"
        )
        print(f"{name}: {len(paths)} images")


if __name__ == "__main__":
    main()
