"""Builds the offline soil map pack from the national soil rasters and the zone map.

Each raster cell with a value, or whose centre lies in an agro-ecological
region, becomes one row of scaled integers. The phone then finds a field's
soil with one primary-key lookup and needs no raster or polygon code.

Needs numpy, rasterio and shapely (requirements-map.txt).
"""

import argparse
import hashlib
import json
import os
import re
import sqlite3
import sys
import tempfile
from pathlib import Path

PACK_ID = "croptimum.soil.map"
SCHEMA_VERSION = 1
PACK_FILE = "soil_map.sqlite"
MANIFEST_FILE = "manifest.json"
SCHEMA_PATH = Path(__file__).resolve().parents[1] / "schema" / "soil_map_v1.sql"

# Column prefix, raster folder and the factor that turns a value into an integer.
PROPERTIES = (
    ("ph", "ph", 100),
    ("cec", "cec", 10),
    ("clay", "clay", 10),
    ("sand", "sand", 10),
    ("silt", "silt", 10),
    ("oc", "organic_carbon", 10),
    ("bd", "bulk_density", 100),
    ("fc", "field_capacity", 1000),
    ("wp", "wilting_point", 1000),
)
DEPTHS = (1, 2, 3, 4, 5)

CLIMATIC = {"WET ZONE": "wet", "INTERMEDIATE ZONE": "intermediate", "DRY ZONE": "dry"}
ELEVATION = {"LOW COUNTRY": "low", "MID COUNTRY": "mid", "UP COUNTRY": "up"}

# Plausible ranges of the unscaled values. A value outside fails the build.
RANGES = {
    "ph": (3.0, 10.0),
    "cec": (0.0, 200.0),
    "clay": (0.0, 100.0),
    "sand": (0.0, 100.0),
    "silt": (0.0, 100.0),
    "oc": (0.0, 60.0),
    "bd": (0.2, 2.5),
    "fc": (0.0, 1.0),
    "wp": (0.0, 1.0),
}

_SEMVER = re.compile(r"(0|[1-9]\d*)(\.(0|[1-9]\d*)){2}(-[0-9A-Za-z.-]+)?")
_TIMESTAMP = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-5][0-9]Z")


class BuildError(Exception):
    """An input is wrong; the message says which and why."""


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def read_grids(rasters: Path):
    """Scaled integer grids by column name, the grid geometry and the file hashes."""
    import numpy as np
    import rasterio

    grids = {}
    hashes = {}
    geometry = None
    for prefix, folder, factor in PROPERTIES:
        for depth in DEPTHS:
            path = rasters / folder / f"SL{depth}.tif"
            if not path.is_file():
                raise BuildError(f"raster missing: {folder}/SL{depth}.tif")
            with rasterio.open(path) as dataset:
                if dataset.crs is None or dataset.crs.to_epsg() != 4326:
                    raise BuildError(f"{folder}/SL{depth}.tif is not in EPSG:4326")
                transform = dataset.transform
                if transform.b != 0 or transform.d != 0:
                    raise BuildError(f"{folder}/SL{depth}.tif is rotated")
                here = (
                    dataset.width,
                    dataset.height,
                    round(transform.c, 9),
                    round(transform.f, 9),
                    round(transform.a, 12),
                    round(-transform.e, 12),
                )
                if geometry is None:
                    geometry = here
                elif here != geometry:
                    raise BuildError(f"{folder}/SL{depth}.tif has a different grid")
                values = dataset.read(1, masked=True).astype("float64")
            data = np.ma.filled(values, np.nan)
            data[~np.isfinite(data)] = np.nan
            low, high = RANGES[prefix]
            present = data[~np.isnan(data)]
            if present.size and (present.min() < low or present.max() > high):
                raise BuildError(
                    f"{folder}/SL{depth}.tif has values outside {low}..{high}: "
                    f"{present.min():.3f}..{present.max():.3f}"
                )
            scaled = np.where(np.isnan(data), np.nan, np.round(data * factor))
            grids[f"{prefix}_{depth}"] = scaled
            hashes[f"{folder}/SL{depth}.tif"] = _file_sha256(path)
    width, height, origin_lon, origin_lat, res_x, res_y = geometry
    if abs(res_x - res_y) > 1e-9:
        raise BuildError("cells are not square")
    return grids, hashes, (width, height, origin_lon, origin_lat, res_x)


def read_zones(path: Path) -> list[dict]:
    from shapely.geometry import shape

    try:
        data = json.loads(path.read_bytes())
    except (OSError, json.JSONDecodeError) as error:
        raise BuildError(f"zones: {error}") from error
    zones = []
    for index, feature in enumerate(data.get("features", []), start=1):
        props = feature.get("properties", {})
        climatic = CLIMATIC.get(str(props.get("CLIMATIC_Z", "")).strip().upper())
        elevation = ELEVATION.get(str(props.get("AGRO_ECO_Z", "")).strip().upper())
        code = str(props.get("ZONE") or props.get("AGRO_ECO_R") or "").strip()
        if climatic is None or elevation is None or not code:
            raise BuildError(f"zone feature {index}: unknown zone names {props}")
        rainfall = props.get("rainfall_mm")
        zones.append(
            {
                "zone_id": index,
                "code": code,
                "climatic_zone": climatic,
                "elevation_band": elevation,
                "terrain": _text(props.get("TERRAIN")),
                "major_soil": _text(props.get("MAJOR_SOIL")),
                "land_use": _text(props.get("LAND_USE")),
                "rainfall_mm": int(rainfall)
                if isinstance(rainfall, (int, float))
                else None,
                "shape": shape(feature["geometry"]),
            }
        )
    if not zones:
        raise BuildError("zones: no features")
    return zones


def _text(value: object) -> str | None:
    if value is None:
        return None
    text = " ".join(str(value).split())
    return text or None


def assign_zones(zones: list[dict], geometry) -> dict[int, int]:
    """Zone id of each cell whose centre lies in a region."""
    from shapely import STRtree
    from shapely.geometry import Point

    width, height, origin_lon, origin_lat, res = geometry
    tree = STRtree([zone["shape"] for zone in zones])
    found = {}
    for row in range(height):
        lat = origin_lat - (row + 0.5) * res
        for col in range(width):
            point = Point(origin_lon + (col + 0.5) * res, lat)
            hits = tree.query(point, predicate="intersects")
            if len(hits):
                found[row * width + col] = zones[int(min(hits))]["zone_id"]
    return found


def cell_rows(grids: dict, zone_of: dict[int, int], geometry) -> list[tuple]:
    import numpy as np

    width, height, *_ = geometry
    columns = [f"{prefix}_{depth}" for prefix, _, _ in PROPERTIES for depth in DEPTHS]
    stack = np.stack([grids[name] for name in columns], axis=-1)
    rows = []
    for row in range(height):
        for col in range(width):
            cell_id = row * width + col
            values = stack[row, col]
            has_soil = not np.all(np.isnan(values))
            zone = zone_of.get(cell_id)
            if not has_soil and zone is None:
                continue
            rows.append(
                (cell_id, zone, *(None if np.isnan(v) else int(v) for v in values))
            )
    return rows


def build_pack(
    *,
    rasters: Path,
    zones: Path,
    sources: Path,
    out_dir: Path,
    pack_version: str,
    created_at: str,
) -> dict:
    if not _SEMVER.fullmatch(pack_version):
        raise BuildError(f"pack version '{pack_version}' is not semantic")
    if not _TIMESTAMP.fullmatch(created_at):
        raise BuildError(f"created-at '{created_at}' is not a UTC timestamp")
    sources_bytes = sources.read_bytes()
    source_list = json.loads(sources_bytes)
    defaults = source_list["defaults"]

    grids, hashes, geometry = read_grids(rasters)
    zone_records = read_zones(zones)
    zone_of = assign_zones(zone_records, geometry)
    rows = cell_rows(grids, zone_of, geometry)
    zones_sha = _file_sha256(zones)
    width, height, origin_lon, origin_lat, res = geometry

    raster_digest = _sha256(json.dumps(hashes, sort_keys=True).encode())
    digests = {
        "lk-national-soil-database": raster_digest,
        "lk-agro-ecological-regions": zones_sha,
    }
    source_rows = []
    for record in source_list["map"]:
        source_rows.append(
            (
                record["sourceId"],
                record["title"],
                record["publisher"],
                record["url"],
                record["snapshotDate"],
                digests[record["sourceId"]],
            )
        )

    info = {
        "packId": PACK_ID,
        "schemaVersion": str(SCHEMA_VERSION),
        "packVersion": pack_version,
        "kbVersion": raster_digest[:12],
        "reviewStatus": defaults["reviewStatus"],
        "createdAt": created_at,
        "gridOriginLon": repr(origin_lon),
        "gridOriginLat": repr(origin_lat),
        "gridResolution": repr(res),
        "gridCols": str(width),
        "gridRows": str(height),
    }
    out_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out_dir) as work:
        pack_path = Path(work) / PACK_FILE
        connection = sqlite3.connect(pack_path)
        try:
            connection.executescript(SCHEMA_PATH.read_text(encoding="utf-8"))
            with connection:
                connection.executemany(
                    "INSERT INTO pack_info VALUES (?, ?)", sorted(info.items())
                )
                connection.executemany(
                    "INSERT INTO source VALUES (?, ?, ?, ?, ?, ?)", sorted(source_rows)
                )
                connection.executemany(
                    "INSERT INTO zone VALUES (:zone_id, :code, :climatic_zone, "
                    ":elevation_band, :terrain, :major_soil, :land_use, :rainfall_mm)",
                    [
                        {k: v for k, v in z.items() if k != "shape"}
                        for z in zone_records
                    ],
                )
                placeholders = ", ".join("?" * (2 + len(PROPERTIES) * len(DEPTHS)))
                connection.executemany(
                    f"INSERT INTO soil_cell VALUES ({placeholders})", rows
                )
            connection.execute("VACUUM")
        finally:
            connection.close()
        data = pack_path.read_bytes()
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
                "cells": len(rows),
                "cellsWithSoil": sum(
                    1 for r in rows if any(v is not None for v in r[2:])
                ),
                "cellsWithZone": sum(1 for r in rows if r[1] is not None),
                "zones": len(zone_records),
                "grid": {"cols": width, "rows": height, "resolutionDeg": res},
            },
            "inputs": {
                "rasters": hashes,
                "zonesSha256": zones_sha,
                "sourcesSha256": _sha256(sources_bytes),
            },
        }
        manifest_path = Path(work) / MANIFEST_FILE
        manifest_path.write_bytes((json.dumps(manifest, indent=2) + "\n").encode())
        os.replace(pack_path, out_dir / PACK_FILE)
        os.replace(manifest_path, out_dir / MANIFEST_FILE)
    return manifest


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument(
        "--rasters", type=Path, required=True, help="folder of <property>/SL<n>.tif"
    )
    parser.add_argument(
        "--zones", type=Path, required=True, help="agro-ecological GeoJSON"
    )
    parser.add_argument("--sources", type=Path, required=True)
    parser.add_argument("--out-dir", type=Path, required=True)
    parser.add_argument("--pack-version", required=True)
    parser.add_argument("--created-at", required=True)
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
