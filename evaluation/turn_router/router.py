"""Python copy of the app's turn router, for replaying saved questions.

It reads the same settings file as the Dart router, so the rules and numbers
exist once. See README.md.
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONFIG = json.loads((ROOT / "packages/croptimum_orchestration/config/turn_router.v1.json").read_text(encoding="utf-8"))
PLACES = ROOT / "apps/mobile/lib/app/turn_inputs"


def _any(patterns, text):
    return any(re.search(p, text, re.I) for p in patterns)


def place_names():
    """English place names, read from the app's own lists."""
    names = {}
    for file in ("sri_lanka_places.dart", "sri_lanka_towns.dart"):
        for group in re.findall(r"english: \[(.*?)\]", (PLACES / file).read_text(encoding="utf-8"), re.S):
            found = re.findall(r"'([^']+)'", group)
            names.update({n: found[0] for n in found})
    return names


_NAMES = place_names()
_PLACE = re.compile(r"\b(" + "|".join(re.escape(n) for n in sorted(_NAMES, key=len, reverse=True)) + r")\b", re.I)


def signs(text, has_photo, place_count=None, config=CONFIG):
    """The reasons this question is hard for the phone. Empty means easy."""
    if place_count is None:
        place_count = len({_NAMES[m.lower()] for m in _PLACE.findall(text)})
    diseases = sum(_any([p], text) for p in config["diseases"].values())
    terms, hard = config["terms"], config["hardSigns"]
    days = sum(_any([p], text) for p in terms["dayWord"])
    found = []
    if days > 1 or _any(hard["severalDays"], text):
        found.append("severalDays")
    if place_count > 1:
        found.append("severalPlaces")
    if diseases > 1 or _any(hard["severalDiseases"], text):
        found.append("severalDiseases")
    if not has_photo and diseases == 0 and _any(terms["plantPart"], text) and _any(terms["symptom"], text):
        found.append("symptomsWithoutPhoto")
    if _any(hard["decision"], text):
        found.append("decision")
    if _any(hard["calculation"], text):
        found.append("calculation")
    if not has_photo and diseases == 0 and _any(hard["followUp"], text):
        found.append("followUp")
    return found


def kind(text, has_photo, config=CONFIG):
    weather = _any(config["terms"]["weather"], text)
    named = any(_any([p], text) for p in config["diseases"].values())
    if has_photo:
        return "photoAndWeather" if weather else "photo"
    if weather:
        return "namedDiseaseAndWeather" if named else "weather"
    return "namedDisease"


def route(text, has_photo, config=CONFIG, **options):
    """Which side has fewer points. The app applies its safety checks as well."""
    found = signs(text, has_photo, config=config, **options)
    cost = config["costs"]["hard" if found else kind(text, has_photo, config)]
    quality = config["quality"]["hard" if found else "easy"]
    loss = lambda q: config["qualityWeight"] * (1 - q)
    phone = cost["phoneSeconds"] / config["targetSeconds"] + loss(quality["phone"])
    cloud = (cost["cloudSeconds"] / config["targetSeconds"] + loss(quality["cloud"])
             + config["tokenWeight"] * cost["cloudTokens"] / config["referenceTokens"])
    # A tie stays on the phone, as in methodology 6.3.
    return dict(site="cloud" if cloud < phone else "phone", signs=found, kind=kind(text, has_photo, config),
                phonePoints=round(phone, 3), cloudPoints=round(cloud, 3))
