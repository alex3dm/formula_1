"""The offline, metric grid sampled by the Monza generators."""

from dataclasses import dataclass
import gzip
import json
import math
from pathlib import Path


HEIGHTMAP_PATH = Path("data/raw/monza_2026/terrain-grid.json.gz")


@dataclass(frozen=True)
class HeightMap:
    origin_wgs84: tuple[float, float, float]
    min_east_m: float
    min_north_m: float
    step_m: float
    columns: int
    rows: int
    reference_elevation_m: float
    _z_cm: tuple[int, ...]

    def sample(self, east_m: float, north_m: float) -> float:
        column = (east_m - self.min_east_m) / self.step_m
        row = (north_m - self.min_north_m) / self.step_m
        if not (0 <= column <= self.columns - 1 and 0 <= row <= self.rows - 1):
            raise ValueError(f"Position outside Monza elevation grid: {east_m}, {north_m}")
        left = min(math.floor(column), self.columns - 2)
        bottom = min(math.floor(row), self.rows - 2)
        x, y = column - left, row - bottom
        southwest = bottom * self.columns + left
        northwest = southwest + self.columns
        south = (1 - x) * self._z_cm[southwest] + x * self._z_cm[southwest + 1]
        north = (1 - x) * self._z_cm[northwest] + x * self._z_cm[northwest + 1]
        return ((1 - y) * south + y * north) / 100


def _finite(value):
    return type(value) in (int, float) and math.isfinite(value)


def load_heightmap(path: Path) -> HeightMap:
    try:
        with gzip.open(path, "rt", encoding="utf-8") as source:
            data = json.load(source)
        if not isinstance(data, dict) or type(data.get("schema_version")) is not int or data["schema_version"] != 1:
            raise ValueError("Unsupported grid schema")
        origin = data["origin_wgs84"]
        if (not isinstance(origin, list) or len(origin) != 3 or not all(map(_finite, origin))
                or not -180 <= origin[0] <= 180 or not -90 <= origin[1] <= 90):
            raise ValueError("Invalid WGS84 origin")
        east, north, step, reference = (data[key] for key in
                                        ("min_east_m", "min_north_m", "step_m", "reference_elevation_m"))
        if not all(map(_finite, (east, north, step, reference))) or step <= 0:
            raise ValueError("Invalid grid spacing, corner or vertical datum")
        columns, rows, values = (data[key] for key in ("columns", "rows", "z_cm"))
        if (type(columns) is not int or type(rows) is not int or min(columns, rows) < 2
                or not isinstance(values, list) or len(values) != rows * columns
                or not all(type(value) is int and -32768 <= value <= 32767 for value in values)):
            raise ValueError("Grid dimensions and relative centimetre samples do not agree")
        return HeightMap(tuple(origin), east, north, step, columns, rows, reference, tuple(values))
    except (OSError, EOFError, KeyError, ValueError, OverflowError) as exc:
        raise ValueError(f"Invalid Monza heightmap {path}: {exc}") from exc
