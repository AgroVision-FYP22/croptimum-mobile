"""Shows where the router sends each question in a saved question file.

    python evaluation/turn_router/replay.py <questions.json>
"""
import json
import sys
from collections import Counter

from router import route

data = json.load(open(sys.argv[1], encoding="utf-8"))
sites = Counter()
for q in data.get("questions") or data["queries"]:
    for i, text in enumerate(q.get("messages") or [q["message"]]):
        r = route(text, bool(q.get("photo")) and i == 0)
        sites[r["site"]] += 1
        print(f"{q['id']}{'b' * i} {r['site']} {r['phonePoints']} {r['cloudPoints']} {', '.join(r['signs']) or 'no hard sign'} | {text}")
print(dict(sites))
