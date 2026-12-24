"""Exports the spray tables the cloud disease agent serves, by running its own code.

The cloud decides which rows belong to a disease: fungicides, or insecticides for
the insect that spreads a virus, without banned or restricted products. Running that
code, instead of copying its rules, keeps the phone's rows the same as the cloud's.

Run it with the Python environment of the cloud engine, on a checkout of the commit
the pack is built from.
"""

import argparse
import hashlib
import json
import sys
from pathlib import Path

# Every cloud file that decides a row, relative to the repository.
SOURCE_FILES = (
    "agentic-engine/data/agronomy/pests_lk.json",
    "agentic-engine/data/regulatory/banned.json",
    "agentic-engine/data/regulatory/disease_fungicides.json",
    "agentic-engine/data/regulatory/recommendations.json",
)
# What the phone stores, by the cloud's field names.
FIELDS = (
    "chemical_verbatim",
    "moa_group",
    "dilution_per_16l",
    "dilution_or_treatment",
    "rate_single",
    "rate_low_foliage",
    "rate_high_foliage",
    "application_interval_days",
    "phi_days",
    "remarks",
    "source_page",
    "vector_of",
)


def active_names(row) -> list[str]:
    """Read as the cloud's check for banned products reads them."""
    names = [active.name for active in row.active_ingredients]
    if not names and row.active_ingredient:
        names = [part.strip() for part in row.active_ingredient.split("+")]
    return [name for name in names if name]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--cloud", type=Path, required=True, help="cloud checkout")
    parser.add_argument("--out", type=Path, required=True)
    arguments = parser.parse_args()
    root = arguments.cloud.resolve()
    sys.path[:0] = [str(root / "agentic-engine/src"), str(root / "shared/src")]

    from agents.workers.disease_agent import grounding
    from agents.workers.disease_agent.tools import ontology_data

    # An installed copy of the engine must not answer for this checkout.
    if root not in Path(ontology_data.__file__).resolve().parents:
        print("error: the engine was not loaded from --cloud", file=sys.stderr)
        return 1

    diseases = {}
    for record in ontology_data.load_ontology():
        rows, withheld = grounding.recommendations_for(
            record["disease_id"], record["crop"]
        )
        if rows or withheld:
            diseases[record["disease_id"]] = {
                "rows": [
                    {
                        "actives": active_names(row),
                        **{field: getattr(row, field) for field in FIELDS},
                    }
                    for row in rows
                ],
                "withheld": withheld,
            }
    document = {
        "files": [
            {
                "path": name,
                "bytes": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
            }
            for name in SOURCE_FILES
            for data in [(root / name).read_bytes()]
        ],
        "diseases": diseases,
    }
    arguments.out.write_text(
        json.dumps(document, indent=1, ensure_ascii=False) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    print(
        f"{len(diseases)} diseases, "
        f"{sum(len(d['rows']) for d in diseases.values())} rows"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
