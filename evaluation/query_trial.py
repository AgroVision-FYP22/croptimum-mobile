"""Prepares input for apps/mobile/lib/query_trial.dart from the cloud baseline.

    python query_trial.py RESULTS_JSONL PHOTO_FOLDER OUT_FOLDER ID [ID ...]

Each query gets the crop the cloud run was given and the forecast days its cloud run used, read from the saved
weather evidence, and the clock is set to the baseline's frozen time. Photos
are checked against the hash in the query set. Do not commit OUT_FOLDER: the
photos' licence is unconfirmed.
"""

import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

DAY = re.compile(r"(\d{4}-\d\d-\d\d) \w+: rain ([\d.]+) mm .*?T (-?[\d.]+)-(-?[\d.]+)C")


def weather_of(record):
    if record["query"]["category"] == "disease":
        return None
    payload = record["state_snapshot"]["workers"]["weather"]["payload"]
    days = {
        date: [float(rain), float(low), float(high)]
        for date, rain, low, high in DAY.findall(payload["evidence"][0]["value_summary"])
    }
    # A question about today was fetched with today only.
    today = record["engine"]["frozen_now"][:10]
    if len(days) < 14 and not (record["query"]["day"] == "today" and today in days):
        raise SystemExit(f"{record['id']}: only {len(days)} forecast days recorded")
    return days


def main():
    results, photos, out, *ids = sys.argv[1:]
    with open(results, encoding="utf-8") as lines:
        records = {r["id"]: r for r in map(json.loads, lines)}
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    queries = []
    for query_id in ids:
        record = records[query_id]
        query = record["query"]
        photo = query["photo"] or None
        if photo:
            source = Path(photos) / photo
            if hashlib.sha256(source.read_bytes()).hexdigest() != query["photo_sha256"]:
                raise SystemExit(f"{photo} is not the photo of the query set")
            shutil.copy(source, out / photo)
        queries.append(
            {
                "id": query_id,
                "message": query["message"],
                "crop": record["request"]["field"]["crop"],
                "photo": photo,
                "weather": weather_of(record),
            }
        )
    now = {records[i]["engine"]["frozen_now"] for i in ids}
    if len(now) != 1:
        raise SystemExit("the records have different clocks")
    text = json.dumps({"now": now.pop(), "queries": queries}, indent=1)
    (out / "input.json").write_text(text, encoding="utf-8")


if __name__ == "__main__":
    main()
