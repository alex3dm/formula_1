"""Extract the Monza ENU grid from the licensed HR-DTM-5m cloud GeoTIFF.

Rasterio and pyproj are needed only to make this public-source extract. The
checked-in grid is sufficient for normal offline builds.
"""

import argparse
import gzip
import json
from pathlib import Path

from tools.fetch_sources import ROOT, _atomic_write
from tools.track.geo import to_enu
from tools.track.monza_heightmap import load_heightmap


DTM_URL = "https://zenodo.org/api/records/24009736/files/HRDM5m_20261030_cog.tif/content"
DTM_DOI = "10.5281/zenodo.24009736"
MIN_EAST, MIN_NORTH = -340, -620
STEP, COLUMNS, ROWS = 5, 401, 553


def _check_destination(path: Path, origin):
    if path.is_symlink():
        raise ValueError(f"Refusing a symlink output: {path}")
    if not path.exists():
        return
    grid = load_heightmap(path)
    if ((grid.origin_wgs84, grid.min_east_m, grid.min_north_m, grid.step_m, grid.columns, grid.rows)
            != (tuple(origin), MIN_EAST, MIN_NORTH, STEP, COLUMNS, ROWS)):
        raise ValueError(f"Refusing an existing grid in another coordinate frame: {path}")


def extract_grid(source_path: str, origin: tuple, control_xy: tuple) -> dict:
    import numpy as np
    from pyproj import Transformer
    import rasterio
    from rasterio.windows import Window

    longitude, latitude, altitude = origin
    to_geodetic = Transformer.from_pipeline(
        "+proj=pipeline "
        f"+step +inv +proj=topocentric +ellps=WGS84 +lon_0={longitude} +lat_0={latitude} +h_0={altitude} "
        "+step +inv +proj=cart +ellps=WGS84 "
        "+step +proj=unitconvert +xy_in=rad +xy_out=deg"
    )
    east, north = np.meshgrid(
        MIN_EAST + STEP * np.arange(COLUMNS),
        MIN_NORTH + STEP * np.arange(ROWS),
    )
    east = np.append(east, control_xy[0])
    north = np.append(north, control_xy[1])
    lon, lat, _ = to_geodetic.transform(east, north, np.zeros(east.size), errcheck=True)
    for index in (0, -2, -1):
        x, y, _ = to_enu(float(lon[index]), float(lat[index]), 0, origin)
        if max(abs(x - east[index]), abs(y - north[index])) > .01:
            raise ValueError("Source coordinates do not match the project's ENU")

    with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_HTTP_TIMEOUT="30",
                      GDAL_HTTP_MAX_RETRY="2"):
        with rasterio.open(source_path) as source:
            if source.crs is None or source.crs.to_epsg() != 6875 or source.res != (5.0, 5.0):
                raise ValueError(f"Expected HR-DTM-5m, EPSG:6875 at 5 m; got {source.crs}, {source.res}")
            project = Transformer.from_crs("EPSG:4326", source.crs.to_wkt(), always_xy=True)
            x, y = project.transform(lon, lat, errcheck=True)
            column, row = (~source.transform) * (x, y)
            column, row = column - .5, row - .5  # Refer to source pixel centers.
            left, top = np.floor(column).astype(int), np.floor(row).astype(int)
            min_col, max_col = int(left.min()), int(left.max()) + 1
            min_row, max_row = int(top.min()), int(top.max()) + 1
            if not (0 <= min_col <= max_col < source.width and 0 <= min_row <= max_row < source.height):
                raise ValueError("The source raster does not cover the Monza crop")
            window = Window(min_col, min_row, max_col - min_col + 1, max_row - min_row + 1)
            pixels = source.read(1, window=window, masked=True).astype(float).filled(np.nan)

    offset_x, offset_y = column - left, row - top
    left, top = left - min_col, top - min_row
    near = pixels[top, left] * (1 - offset_x) + pixels[top, left + 1] * offset_x
    far = pixels[top + 1, left] * (1 - offset_x) + pixels[top + 1, left + 1] * offset_x
    samples = near * (1 - offset_y) + far * offset_y
    if not np.isfinite(samples).all():
        raise ValueError("Source crop contains missing elevations at Monza")
    reference = float(samples[-1])
    return dict(
        schema_version=1, origin_wgs84=list(origin),
        min_east_m=MIN_EAST, min_north_m=MIN_NORTH, step_m=STEP, columns=COLUMNS, rows=ROWS,
        reference_elevation_m=round(reference, 4), source_doi=DTM_DOI, source_crs="EPSG:6875",
        z_cm=np.rint((samples[:-1] - reference) * 100).astype(int).tolist(),
    )


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--source", default=DTM_URL, help="Local copy of the same GeoTIFF, if available")
    args = parser.parse_args(argv)
    try:
        track = json.loads((ROOT / "data/monza_2026/track.json").read_text())
        origin = tuple(track["origin_wgs84"])
        control = tuple(track["main"]["stations"][0]["position_enu"][:2])
        _check_destination(args.output, origin)
        grid = extract_grid(args.source, origin, control)
        _check_destination(args.output, origin)
        body = json.dumps(grid, separators=(",", ":"), allow_nan=False).encode()
        _atomic_write(args.output, gzip.compress(body, mtime=0))
    except (ImportError, OSError, ValueError) as exc:
        parser.error(str(exc))
    print(f"{args.output}: {COLUMNS} × {ROWS}, datum {grid['reference_elevation_m']:.2f} m")


if __name__ == "__main__":
    main()
