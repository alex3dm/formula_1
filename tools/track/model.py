"""Validated, provenance-aware meter-scale road paths and their cross-sections."""
import argparse
from bisect import bisect_right
from dataclasses import dataclass
import json
import math
from pathlib import Path
from tools.track.circuits import circuit_spec

Vec3 = tuple[float, float, float]

# Shared road/pit/kerb tessellation. Narrow bends need finer rows than the
# initial 2 m trial; this does not alter the accepted geographic centreline.
SURFACE_SPACING_M = 0.5


def _v3(value) -> Vec3:
    if len(value) != 3:
        raise ValueError("A position must contain three coordinates")
    result = tuple(float(v) for v in value)
    if not all(math.isfinite(v) for v in result):
        raise ValueError("Coordinates must be finite")
    return result


def _unit(v):
    length = math.sqrt(sum(x * x for x in v))
    if length < 1e-10:
        raise ValueError("Degenerate direction")
    return tuple(x / length for x in v)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


@dataclass
class Station:
    position_enu: Vec3
    left_width_m: float
    right_width_m: float
    bank_deg: float
    source_ids: list[str]
    confidence: str


@dataclass
class RoadPath:
    closed: bool
    stations: list[Station]

    @property
    def length_m(self):
        return sum(math.dist(a.position_enu, b.position_enu) for a, b in zip(self.stations, self.stations[1:]))


@dataclass
class Turn:
    id: int
    s_m: float
    source_ids: list[str]


@dataclass
class RoadSection:
    s_m: float
    center: Vec3
    tangent: Vec3
    left: Vec3
    up: Vec3
    left_width_m: float
    right_width_m: float
    source_ids: list[str]
    confidence: str


@dataclass
class TrackData:
    circuit_id: str
    historical_epoch: str
    units: str
    official_length_m: float
    origin_wgs84: Vec3
    direction: str
    main: RoadPath
    pit: RoadPath
    turns: list[Turn]
    spawn: dict


def _path(data):
    return RoadPath(data["closed"], [Station(_v3(s["position_enu"]), float(s["left_width_m"]),
                    float(s["right_width_m"]), float(s["bank_deg"]), list(s["source_ids"]), s["confidence"])
                    for s in data["stations"]])


def load_track(path: Path) -> TrackData:
    try:
        data = json.loads(Path(path).read_text())
        if data["schema_version"] != 1:
            raise ValueError("Unsupported track schema")
        track = TrackData(data["circuit_id"], data["historical_epoch"], data["units"], float(data["official_length_m"]),
                          _v3(data["origin_wgs84"]), data["direction"], _path(data["main"]), _path(data["pit"]),
                          [Turn(int(t["id"]), float(t["s_m"]), list(t["source_ids"])) for t in data["turns"]], data["spawn"])
        errors = validate_track(track)
        if errors:
            raise ValueError("; ".join(errors))
        return track
    except (KeyError, TypeError, OverflowError) as exc:
        raise ValueError(f"Invalid track structure: {exc}") from exc


def validate_track(track: TrackData) -> list[str]:
    errors = []
    try:
        spec = circuit_spec(track.circuit_id)
    except ValueError as exc:
        return [str(exc)]
    if track.historical_epoch != spec.epoch or track.units != "m":
        errors.append(f"Requires the full {spec.circuit_id} layout in meters at {spec.epoch}")
    if track.official_length_m != spec.official_length_m or track.direction != spec.direction:
        errors.append("Invalid official length or direction")
    lon, lat, _ = track.origin_wgs84
    if not spec.lon_bounds[0] <= lon <= spec.lon_bounds[1] or not spec.lat_bounds[0] <= lat <= spec.lat_bounds[1]:
        errors.append(f"Origin is outside the accepted {spec.circuit_id} region; check longitude/latitude order")
    # A coarse identity guard, NOT a survey-accuracy tolerance or a length fit.
    if not 5500 <= track.main.length_m <= 6200:
        errors.append("Main length is inconsistent with the full circuit; short layouts are not accepted")
    for name, path in (("main", track.main), ("pit", track.pit)):
        if not isinstance(path.closed, bool) or path.closed != (name == "main"):
            errors.append(f"Invalid {name} closure flag")
        if len(path.stations) < (4 if path.closed else 2):
            errors.append(f"Too few {name} stations")
            continue
        for s in path.stations:
            values = (*s.position_enu, s.left_width_m, s.right_width_m, s.bank_deg)
            if not all(math.isfinite(v) for v in values):
                errors.append(f"Nonfinite {name} station")
            if max(abs(s.position_enu[0]), abs(s.position_enu[1])) > 10000 or abs(s.position_enu[2]) > 1000:
                errors.append("Position outside local circuit region; check coordinate order/units")
            if min(s.left_width_m, s.right_width_m) <= 0 or abs(s.bank_deg) >= 80:
                errors.append(f"Invalid {name} width/bank")
            if not s.source_ids or s.confidence not in ("verified", "estimated"):
                errors.append(f"Missing {name} provenance/confidence")
        for a, b in zip(path.stations, path.stations[1:]):
            if math.dist(a.position_enu, b.position_enu) < 1e-7:
                errors.append(f"Consecutive duplicate {name} stations")
        if path.closed:
            first, last = path.stations[0], path.stations[-1]
            if math.dist(first.position_enu, last.position_enu) > 1e-5:
                errors.append("Main loop is not closed")
            if (first.left_width_m, first.right_width_m, first.bank_deg) != (last.left_width_m, last.right_width_m, last.bank_deg):
                errors.append("Closed endpoint profiles differ")
            area2 = sum(a.position_enu[0] * b.position_enu[1] - b.position_enu[0] * a.position_enu[1]
                        for a, b in zip(path.stations, path.stations[1:]))
            if area2 >= 0:
                errors.append("Main path is not clockwise in ENU coordinates")
    if [turn.id for turn in track.turns] != list(range(1, spec.turn_count + 1)):
        errors.append(f"Exactly the {spec.turn_count} FIA turn IDs are required")
    for turn in track.turns:
        if not math.isfinite(turn.s_m) or not 0 <= turn.s_m < track.main.length_m or not turn.source_ids:
            errors.append(f"Invalid turn {turn.id} position/provenance")
    try:
        _v3(track.spawn["position_enu"])
        _unit(_v3(track.spawn["forward_enu"]))
    except (ValueError, KeyError, TypeError):
        errors.append("Invalid spawn")
    return errors


def sample_sections(path: RoadPath, spacing_m: float) -> list[RoadSection]:
    if not math.isfinite(spacing_m) or spacing_m <= 0:
        raise ValueError("Sampling spacing must be positive and finite")
    cumulative = [0.0]
    for a, b in zip(path.stations, path.stations[1:]):
        length = math.dist(a.position_enu, b.position_enu)
        if length <= 0:
            raise ValueError("Degenerate path segment")
        cumulative.append(cumulative[-1] + length)
    total = cumulative[-1]
    if total <= 0:
        raise ValueError("Empty path")
    count = max(1, math.ceil(total / spacing_m))
    points = []
    profiles = []
    for index in range(count if path.closed else count + 1):
        distance = index * total / count
        i = min(bisect_right(cumulative, distance) - 1, len(path.stations) - 2)
        a, b = path.stations[i:i + 2]
        t = (distance - cumulative[i]) / (cumulative[i + 1] - cumulative[i])
        points.append(tuple(x + t * (y - x) for x, y in zip(a.position_enu, b.position_enu)))
        profiles.append((distance, a, b, t))
    sections = []
    for i, (distance, a, b, t) in enumerate(profiles):
        prev = points[(i - 1) % len(points)] if path.closed else points[max(i - 1, 0)]
        after = points[(i + 1) % len(points)] if path.closed else points[min(i + 1, len(points) - 1)]
        tangent = _unit(tuple(y - x for x, y in zip(prev, after)))
        flat_left = _unit((-tangent[1], tangent[0], 0.0))
        flat_up = _unit(_cross(tangent, flat_left))
        bank = math.radians(a.bank_deg + (b.bank_deg - a.bank_deg) * t)
        left = tuple(math.cos(bank) * x + math.sin(bank) * y for x, y in zip(flat_left, flat_up))
        sections.append(RoadSection(distance, points[i], tangent, left, _unit(_cross(tangent, left)),
                        a.left_width_m + (b.left_width_m - a.left_width_m) * t,
                        a.right_width_m + (b.right_width_m - a.right_width_m) * t,
                        sorted(set(a.source_ids + b.source_ids)),
                        "verified" if a.confidence == b.confidence == "verified" else "estimated"))
    return sections


def edge_points(section: RoadSection) -> tuple[Vec3, Vec3]:
    return (tuple(c + x * section.left_width_m for c, x in zip(section.center, section.left)),
            tuple(c - x * section.right_width_m for c, x in zip(section.center, section.left)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--validate", type=Path, required=True)
    args = parser.parse_args()
    try:
        track = load_track(args.validate)
    except (ValueError, OSError) as exc:
        parser.exit(1, f"INVALID: {exc}\n")
    print(json.dumps(dict(circuit=track.circuit_id, turns=len(track.turns), measured_length_m=track.main.length_m,
                         official_length_m=track.official_length_m, validation="OK"), indent=2))


if __name__ == "__main__":
    main()
