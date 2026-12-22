import json
import sqlite3
from contextlib import closing
from pathlib import Path

import pytest

np = pytest.importorskip("numpy")
rasterio = pytest.importorskip("rasterio")
pytest.importorskip("shapely")

import build_soil_map_pack as pack

ORIGIN_LON, ORIGIN_LAT, RES = 80.0, 8.0, 0.5
VALUES = {
    "ph": 5.25,
    "cec": 12.34,
    "clay": 20.0,
    "sand": 50.0,
    "silt": 30.0,
    "organic_carbon": 1.26,
    "bulk_density": 1.31,
    "field_capacity": 0.305,
    "wilting_point": 0.152,
}


def write_rasters(folder: Path) -> None:
    from rasterio.transform import from_origin

    for _, name, _ in pack.PROPERTIES:
        (folder / name).mkdir(parents=True)
        for depth in pack.DEPTHS:
            data = np.full((2, 3), VALUES[name], dtype="float32")
            data[1, 2] = -3.4e38  # no value
            with rasterio.open(
                folder / name / f"SL{depth}.tif",
                "w",
                driver="GTiff",
                height=2,
                width=3,
                count=1,
                dtype="float32",
                crs="EPSG:4326",
                nodata=-3.4e38,
                transform=from_origin(ORIGIN_LON, ORIGIN_LAT, RES, RES),
            ) as dataset:
                dataset.write(data, 1)


def write_zones(path: Path) -> None:
    # Covers the centres of the first column only.
    ring = [[80.0, 7.0], [80.4, 7.0], [80.4, 8.0], [80.0, 8.0], [80.0, 7.0]]
    path.write_text(
        json.dumps(
            {
                "type": "FeatureCollection",
                "features": [
                    {
                        "type": "Feature",
                        "properties": {
                            "ZONE": "WL1",
                            "CLIMATIC_Z": "WET ZONE",
                            "AGRO_ECO_Z": "LOW COUNTRY",
                            "TERRAIN": "Flat",
                            "MAJOR_SOIL": "Test soil",
                            "LAND_USE": "Paddy",
                            "rainfall_mm": 2500,
                        },
                        "geometry": {"type": "Polygon", "coordinates": [ring]},
                    }
                ],
            }
        )
    )


def test_cells_are_scaled_and_zoned(tmp_path: Path) -> None:
    rasters = tmp_path / "rasters"
    write_rasters(rasters)
    write_zones(tmp_path / "zones.geojson")
    sources = tmp_path / "sources.json"
    sources.write_text(
        json.dumps(
            {
                "defaults": {
                    "publisher": "p",
                    "reviewStatus": "unreviewed",
                    "rightsStatus": "unconfirmed",
                },
                "map": [
                    {
                        "sourceId": "lk-national-soil-database",
                        "title": "t",
                        "publisher": "p",
                        "url": "urn:x",
                        "snapshotDate": "2026-01-01",
                    },
                    {
                        "sourceId": "lk-agro-ecological-regions",
                        "title": "t",
                        "publisher": "p",
                        "url": "urn:y",
                        "snapshotDate": "2026-01-01",
                    },
                ],
            }
        )
    )
    out = tmp_path / "out"
    manifest = pack.build_pack(
        rasters=rasters,
        zones=tmp_path / "zones.geojson",
        sources=sources,
        out_dir=out,
        pack_version="0.1.0",
        created_at="2026-01-01T00:00:00Z",
    )
    assert manifest["coverage"]["cells"] == 5
    with closing(sqlite3.connect(out / pack.PACK_FILE)) as db:
        info = dict(db.execute("SELECT key, value FROM pack_info"))
        assert (info["gridCols"], info["gridRows"]) == ("3", "2")
        assert float(info["gridOriginLon"]) == ORIGIN_LON
        first = db.execute(
            "SELECT zone_id, ph_1, cec_1, oc_1, bd_5, fc_3, wp_2 FROM soil_cell WHERE cell_id = 0"
        ).fetchone()
        assert first == (1, 525, 123, 13, 131, 305, 152)
        # Second column lies outside the zone; last cell has no value and no zone.
        assert db.execute(
            "SELECT zone_id FROM soil_cell WHERE cell_id = 1"
        ).fetchone() == (None,)
        assert db.execute(
            "SELECT count(*) FROM soil_cell WHERE cell_id = 5"
        ).fetchone() == (0,)
        assert db.execute(
            "SELECT climatic_zone, elevation_band FROM zone"
        ).fetchall() == [("wet", "low")]


def test_values_out_of_range_fail(tmp_path: Path) -> None:
    rasters = tmp_path / "rasters"
    VALUES["ph"] = 14.5
    try:
        write_rasters(rasters)
        with pytest.raises(pack.BuildError, match="outside"):
            pack.read_grids(rasters)
    finally:
        VALUES["ph"] = 5.25
