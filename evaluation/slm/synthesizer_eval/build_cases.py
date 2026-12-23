"""Writes cases/tune.jsonl and cases/unseen.jsonl: 25 checked findings each.

python3 build_cases.py CATALOG.json PACKS_FOLDER PEST_DOCUMENTS.sqlite
"""

import json
import pathlib
import random
import sys

from checked_text import Builder, load_catalog, make

A, D = "note.approximate_location", "note.one_day_covered"
MIX = [
    (["weather"], [A]), (["weather"], [A, D]), (["weather_missing"], [A]),
    (["fertilizer"], []), (["fertilizer"], []), (["choices"], [A]),
    (["profile"], [A]), (["profile"], []), (["soil_test"], []), (["soil_test"], []),
    (["guidance"], []), (["guidance"], []), (["guidance"], []),
    (["pest"], []), (["pest_uncertain"], []), (["pest_lookup"], []),
    (["pest", "weather"], [A]), (["pest_uncertain", "weather"], [A]),
    (["pest", "soil_test"], []), (["fertilizer", "weather"], [A]),
    (["choices", "weather"], [A]), (["profile", "weather"], [A]),
    (["guidance", "weather"], [A]), (["soil_test", "weather"], [A]),
    (["fertilizer", "weather_unavailable"], []),
]


def main():
    catalog, packs, pests = sys.argv[1:4]
    out = pathlib.Path(__file__).parent / "cases"
    out.mkdir(exist_ok=True)
    for split, seed in (("tune", 71), ("unseen", 72)):
        builder = Builder(load_catalog(catalog), packs, pests, random.Random(seed), split)
        with open(out / f"{split}.jsonl", "w", encoding="utf-8") as f:
            for i, (kinds, notes) in enumerate(MIX):
                case = {"id": f"{split}-{i + 1:02}", **make(builder, kinds, notes)}
                f.write(json.dumps(case, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
