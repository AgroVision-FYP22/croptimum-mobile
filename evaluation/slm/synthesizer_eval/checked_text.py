"""Builds checked findings in the app's own words from the real knowledge packs.

The wording comes from the shipped English catalog (dump_catalog.dart); this
file only chooses contents and line order, following the three renderers in
packages/croptimum_agents/lib/src/{weather,pest,soil}. Sources and crops are
split by hash, so an unseen example never shares a passage, pest or fertilizer
table with a tuning (or training) one.
"""

import hashlib
import json
import re
import sqlite3

NAMES = {
    "urea": "Urea", "tsp": "TSP", "mop": "MOP",
    "zinc_sulphate": "Zinc sulphate", "kieserite": "Kieserite",
}
NEEDS = [
    "your zone (wet, intermediate or dry) or field location",
    "whether it is irrigated or rainfed",
    "whether it is upland or rice-based land",
    "your district",
    "whether it is a pole or bush type",
    "the variety age in months",
]


def unseen(name):
    """A fixed 40% of names belong to the unseen half."""
    return int(hashlib.sha256(name.encode()).hexdigest(), 16) % 10 < 4


def tenths(v):
    return str(v // 10) if v % 10 == 0 else f"{v // 10}.{v % 10}"


def shorten(text, limit=280):
    clean = re.sub(r"\s+", " ", text.strip())
    if len(clean) <= limit:
        return clean
    cut = clean[:limit]
    return (cut[: cut.rfind(" ")] if " " in cut else cut) + "…"


def texture(clay, sand):
    silt = 100 - clay - sand
    if clay >= 40:
        return "clay" if sand <= 45 else "sandy clay"
    if clay >= 35 and sand > 45:
        return "sandy clay"
    if clay >= 27:
        return "clay loam" if sand <= 45 else "sandy clay loam"
    if clay >= 20 and silt < 28 and sand > 45:
        return "sandy clay loam"
    if sand > 85:
        return "sand"
    if sand > 70 and clay < 15:
        return "loamy sand"
    if sand > 52 or (clay < 7 and silt < 50):
        return "sandy loam"
    return "loam"


class Builder:
    def __init__(self, catalog, packs, pests, rng, split):
        self.t = catalog
        self.rng = rng
        self.soil = sqlite3.connect(f"file:{packs}/soil/soil_knowledge.sqlite?mode=ro", uri=True)
        self.map = sqlite3.connect(f"file:{packs}/soil_map/soil_map.sqlite?mode=ro", uri=True)
        self.pest_db = sqlite3.connect(f"file:{pests}?mode=ro", uri=True)
        self._want = want = split == "unseen"
        rows = self.soil.execute(
            "select heading, body, title, snapshot_date from passage join source using (source_id)"
        ).fetchall()
        self.passages = [r for r in rows if unseen(r[2]) == want and len(r[1]) > 80]
        self.schedules = [
            r for r in self.soil.execute(
                "select schedule_id, label, unit, title, snapshot_date, note, display_name"
                " from schedule join source using (source_id)"
                " join schedule_crop using (schedule_id) join crop using (crop_id)"
            ).fetchall() if unseen(r[6]) == want
        ]
        self.crops = [
            r for r in self.soil.execute(
                "select display_name, ph_min_tenths, ph_max_tenths, title, snapshot_date"
                " from crop join source on ph_source_id = source_id"
            ).fetchall() if unseen(r[0]) == want
        ]
        self.pests = [
            r for r in self.pest_db.execute(
                "select label, heading, body from passages join documents on pest = 'pest' || id"
            ).fetchall() if unseen(r[0]) == want and len(r[2]) > 60
        ]

    def m(self, key, **args):
        return re.sub(r"\{(\w+)\}", lambda x: str(args[x[1]]), self.t[key])

    def source(self, title, date, confirm=False):
        when = "copy date unknown" if date == "unknown" else f"copied {date}"
        return self.m("soil.source_confirm" if confirm else "soil.source", title=title, date=when)

    # One finding each: a list of lines.

    def weather(self, missing=False):
        r = self.rng
        month, day = r.randint(1, 12), r.randint(2, 28)
        date, before = f"2027-{month:02}-{day:02}", f"2027-{month:02}-{day - 1:02}"
        low = r.randint(140, 260)
        rain = r.choice([0, 0, r.randint(1, 60), r.randint(60, 900)])
        out = [self.m("weather.rain_missing") if missing
               else self.m("weather.rain", date=date, rain=tenths(rain))]
        out += [
            self.m("weather.temperature", min=tenths(low), max=tenths(low + r.randint(30, 100))),
            self.m("weather.issued", issued=f"{before} {r.randint(0, 23):02}:{r.randint(0, 59):02}"),
            self.m("weather.grid_cell"),
        ]
        return out

    def weather_expired(self):
        return [self.m("weather.expired")]

    def weather_unavailable(self):
        return [self.m("weather.unavailable")]

    def pest(self):
        name, _, body = self.rng.choice(self.pests)
        return [
            self.m("pest.identified", name=name), self.m("pest.not_probability"),
            shorten(body),
            self.m("pest.source", document=name.replace(" ", "_") + "_profile", version="pest-pack-1"),
        ]

    def pest_lookup(self):
        name, _, body = self.rng.choice(self.pests)
        return [
            self.m("pest.guidance_intro", name=name), shorten(body),
            self.m("pest.source", document=name.replace(" ", "_") + "_profile", version="pest-pack-1"),
        ]

    def pest_uncertain(self):
        names = self.rng.sample(sorted({p[0] for p in self.pests}), 3)
        return [
            self.m("pest.possibilities", names=", ".join(names)),
            self.m("pest.not_probability"), self.m("pest.uncertain"),
        ]

    def fertilizer(self):
        sid, label, unit, title, date, note, crop = self.rng.choice(self.schedules)
        out = [self.m("soil.fert_intro", crop=crop, label=label,
                      unit="kg per hectare" if unit == "kg_ha" else "grams per plant")]
        area = self.rng.choice([None, 4, 8, 20]) if unit == "kg_ha" else None
        stages = {}
        order = list(NAMES)
        for o, stage, f, amount, test in self.soil.execute(
            "select stage_ordinal, stage, fertilizer, amount_tenths, soil_test_advised"
            " from application where schedule_id = ? order by stage_ordinal", (sid,)):
            stages.setdefault((o, stage), [])
            if amount:
                stages[(o, stage)].append((order.index(f), f, amount, test))
        starred = False
        for (_, stage), amounts in stages.items():
            amounts.sort()
            starred |= any(a[3] for a in amounts)
            words = ", ".join(f"{NAMES[f]} {tenths(a)}{'*' if t else ''}" for _, f, a, t in amounts) or "nothing"
            if area and amounts:
                totals = ", ".join(tenths(round(a * area / 100) * 10) for _, _, a, _ in amounts)
                out.append(self.m("soil.fert_stage_field", stage=stage, amounts=words, totals=totals))
            else:
                out.append(self.m("soil.fert_stage", stage=stage, amounts=words))
        if starred:
            out.append(self.m("soil.fert_soil_test"))
        if note:
            out.append(self.m("soil.fert_note", note=note))
        if area:
            out.append(self.m("soil.fert_field_rounded"))
        elif unit == "kg_ha":
            out.append(self.m("soil.fert_acre"))
        return out + [self.source(title, date, confirm=True)]

    def choices(self):
        crop = self.rng.choice(self.schedules)[6]
        rows = [s for s in self.schedules if s[6] == crop]
        labels = [s[1] for s in rows]
        if len(set(labels)) < 2:
            labels = ["Rainfed", "Irrigated"]
        return [
            self.m("soil.fert_choices", crop=crop, choices="; ".join(dict.fromkeys(labels))),
            self.m("soil.fert_need", needs=" or ".join(self.rng.sample(NEEDS, self.rng.randint(1, 2)))),
            self.source(rows[0][3], rows[0][4]),
        ]

    def no_table(self):
        crop = self.rng.choice(self.crops)
        return [self.m("soil.fert_no_table", crop=crop[0])]

    def profile(self):
        r = self.rng
        cells = self.map.execute("select count(*) from soil_cell").fetchone()[0]
        while True:
            row = self.map.execute(
                "select code, climatic_zone, elevation_band, major_soil, rainfall_mm, ph_1, cec_1,"
                " clay_1, sand_1, oc_1, fc_1, wp_1 from soil_cell join zone using (zone_id)"
                " limit 1 offset ?", (r.randrange(cells),)).fetchone()
            if row and None not in row and unseen(row[0]) == self._want:
                break
        code, zone, band, major, rain, *_ = row
        ph, clay, sand = r.randint(440, 790), r.randint(60, 450), 0
        sand = r.randint(200, 1000 - clay)
        level = lambda v, cuts: ["very low", "low", "moderate", "good"][sum(v >= c for c in cuts)]
        oc, cec, awc = r.randint(4, 40), r.randint(30, 300), r.randint(40, 180)
        phband = next(n for top, n in [
            (450, "extremely acidic"), (550, "strongly acidic"), (600, "moderately acidic"),
            (650, "slightly acidic"), (730, "near neutral"), (780, "neutral to slightly alkaline"),
            (840, "moderately alkaline")] if ph <= top)
        out = [
            self.m("soil.zone_soil", code=code, zone=zone, band=f"{band} country", soil=major),
            self.m("soil.rainfall", rain=rain),
            self.m("soil.topsoil_ph", ph=f"{ph // 100}.{ph % 100:02}", band=phband),
            self.m("soil.topsoil_texture", texture=texture(clay / 10, sand / 10), clay=tenths(clay), sand=tenths(sand)),
            self.m("soil.topsoil_oc", oc=tenths(oc), level=level(oc, (6, 10, 20))),
            self.m("soil.topsoil_cec", cec=tenths(cec), level=level(cec, (50, 100, 150))),
            self.m("soil.topsoil_water", awc=f"0.{awc:03}", level=level(awc, (50, 100, 150))),
        ]
        if r.random() < 0.4:
            crop, low, high, *_ = r.choice(self.crops)
            key = "below" if ph < low * 10 else "above" if ph > high * 10 else "within"
            out.append(self.m(f"soil.crop_ph_{key}", crop=crop, min=tenths(low), max=tenths(high),
                              ph=f"{ph // 100}.{ph % 100:02}"))
        return out + [
            self.m("soil.map_caveat"),
            self.source("Agro-ecological regions of Sri Lanka (WGS84)", "2026-12-05"),
        ]

    def soil_test(self):
        r = self.rng
        crop, low, high, title, date = r.choice(self.crops)
        ph = r.randint(44, 82)
        key = "below" if ph < low else "above" if ph > high else "within"
        out = [
            self.m(f"soil.test_{key}", crop=crop, ph=tenths(ph), min=tenths(low), max=tenths(high)),
            self.m("soil.user_test"),
        ]
        sources = [self.source(title, date)]
        if key == "below":
            levels = [l for (l,) in self.soil.execute("select distinct ph_tenths from lime_rate order by 1")]
            near = [l for l in levels if l == ph] or (
                [max(l for l in levels if l < ph), min(l for l in levels if l > ph)]
                if levels[0] < ph < levels[-1] else [levels[0]])
            for l in near:
                rates = ", ".join(f"{x.replace('_', ' ')} {kg}" for x, kg in self.soil.execute(
                    "select texture, kg_ha from lime_rate where ph_tenths = ? order by texture", (l,)))
                out.append(self.m("soil.lime_rows", ph=tenths(l), rates=rates))
            if ph not in levels:
                out.append(self.m("soil.lime_between" if len(near) == 2 else "soil.lime_edge"))
            out.append(self.m("soil.lime_caveat"))
            sources.append(self.source("FAO Fertilizer and Plant Nutrition Bulletin 16, Table 38", "2026-08-27", True))
        return out + sources

    def guidance(self):
        first = self.rng.choice(self.passages)
        rows = [first]
        others = [p for p in self.passages if p[2] == first[2] and p is not first]
        if others and self.rng.random() < 0.6:
            rows.append(self.rng.choice(others))
        return [
            self.m("soil.passage", heading=h.split(" > ")[-1], text=shorten(b)) for h, b, *_ in rows
        ] + [self.source(first[2], first[3])]



NOTES = ("note.approximate_location", "note.one_day_covered")


def make(builder, kinds, notes=()):
    """One case: the findings of each kind in order, then the turn notes."""
    findings = []
    for kind in kinds:
        findings.append(builder.weather(True) if kind == "weather_missing" else getattr(builder, kind)())
    lines = [line for f in findings for line in f] + [builder.m(n) for n in notes]
    return {"kinds": list(kinds), "findings": findings, "checked": "\n".join(lines)}


def load_catalog(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)
