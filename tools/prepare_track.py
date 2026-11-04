"""Offline, reproducible conversion of approved historical OSM records.

Original horizontal positions are retained; zero local elevation and road
profiles are explicitly estimated in data/reconstruction_2021.json.
"""
import argparse
from bisect import bisect_right
import json
import math
from pathlib import Path
from tools.fetch_sources import _atomic_write
from tools.track.geo import to_enu
from tools.track.curves import refine_centerline
from tools.track.model import load_track

ROOT = Path(__file__).resolve().parents[1]
EPOCH = "2021-09-26T00:00:00Z"


def way_positions(raw: dict, origin: tuple) -> list[tuple]:
    if raw.get("historical_epoch") != EPOCH:
        raise ValueError("Source is not the historical 2021 snapshot")
    nodes = {e["id"]: e for e in raw["elements"] if e["type"] == "node"}
    ways = [e for e in raw["elements"] if e["type"] == "way"]
    if len(ways) != 1 or ways[0]["timestamp"] > EPOCH:
        raise ValueError("Expected exactly one historical way")
    positions = []
    for node_id in ways[0]["nodes"]:
        node = nodes.get(node_id)
        if not node or node["timestamp"] > EPOCH or node.get("visible") is False:
            raise ValueError(f"Missing/historically invalid node {node_id}")
        if not 39.942 <= node["lon"] <= 39.975 or not 43.398 <= node["lat"] <= 43.417:
            raise ValueError("OSM coordinates outside the accepted Sochi region")
        e, n, _ = to_enu(node["lon"], node["lat"], 0, origin)
        positions.append((e, n, 0.0))
    return positions


def rotate_closed(positions: list[tuple], segment: int, fraction: float) -> tuple[list[tuple], float]:
    if len(positions) < 4 or positions[0] != positions[-1]:
        raise ValueError("The source main loop must be closed")
    if not 0 <= segment < len(positions) - 1 or not 0 < fraction < 1:
        raise ValueError("Start must lie inside an existing segment")
    a, b = positions[segment:segment + 2]
    start = tuple(x + fraction * (y - x) for x, y in zip(a, b))
    offset = sum(math.dist(a, b) for a, b in zip(positions[:segment], positions[1:segment + 1]))
    offset += fraction * math.dist(a, b)
    return [start, *positions[segment + 1:-1], *positions[:segment + 1], start], offset


def _profile(records, field, distance):
    i = max(0, bisect_right([r["s_m"] for r in records], distance) - 1)
    a = records[i]
    if i + 1 == len(records):
        return a[field]
    b = records[i + 1]
    t = (distance - a["s_m"]) / (b["s_m"] - a["s_m"])
    return a[field] + t * (b[field] - a[field])


def annotate_spawn(positions, *, start_line_s_m, control_line_s_m):
    cumulative=[0.0]
    for a,b in zip(positions,positions[1:]):
        length=math.dist(a,b)
        if length<=0:
            raise ValueError('Degenerate spawn path')
        cumulative.append(cumulative[-1]+length)
    total=cumulative[-1]
    if not all(math.isfinite(v) and 0<=v<total for v in (start_line_s_m,control_line_s_m)):
        raise ValueError('Start/control annotations must lie on the accepted route')
    i=min(bisect_right(cumulative,start_line_s_m)-1,len(positions)-2)
    a,b=positions[i:i+2]
    length=cumulative[i+1]-cumulative[i]
    t=(start_line_s_m-cumulative[i])/length
    return dict(position_enu=[x+(y-x)*t for x,y in zip(a,b)],
                forward_enu=[(y-x)/length for x,y in zip(a,b)],
                start_line_s_m=start_line_s_m,control_line_s_m=control_line_s_m,
                source_ids=['fia-map-2021','reconstruction-2021'],confidence='estimated')


def prepare(root: Path = ROOT):
    config = json.loads((root / "data/reconstruction_2021.json").read_text())
    origin = tuple(config["origin_wgs84"])
    raw_main = json.loads((root / "data/raw/osm-main-20210926.json").read_text())
    raw_pit = json.loads((root / "data/raw/osm-pit-20210926.json").read_text())
    main = way_positions(raw_main, origin)
    pit = way_positions(raw_pit, origin)
    cumulative = [0.0]
    for a, b in zip(main, main[1:]):
        cumulative.append(cumulative[-1] + math.dist(a, b))
    positions, offset = rotate_closed(main, config["start_segment_index"], config["start_segment_fraction"])
    # Interpolate through, never remove/scale, the accepted OSM node positions.
    positions, _ = refine_centerline(positions, closed=True, spacing_m=1.0, envelope_m=0.5)
    pit, _ = refine_centerline(pit, closed=False, spacing_m=1.0, envelope_m=0.5)
    refined_s = {positions[0]: 0.0}
    total = 0.0
    for a, b in zip(positions, positions[1:]):
        total += math.dist(a, b)
        if b not in refined_s:
            refined_s[b] = total
    stations = []
    distance = 0.0
    for i, p in enumerate(positions):
        width = _profile(config["width_profile"], "width_m", distance)
        bank = _profile(config["bank_profile"], "bank_deg", distance)
        stations.append(dict(position_enu=list(p), left_width_m=width / 2, right_width_m=width / 2,
                             bank_deg=bank, source_ids=["osm-main-2021", "reconstruction-2021"], confidence="estimated"))
        if i + 1 < len(positions):
            distance += math.dist(p, positions[i + 1])
    # Same physical cross-section at the duplicated closure record.
    stations[-1] = dict(stations[0])
    pit_stations = [dict(position_enu=list(p), left_width_m=config["pit_width_m"] / 2,
                        right_width_m=config["pit_width_m"] / 2, bank_deg=0,
                        source_ids=["osm-pit-2021", "reconstruction-2021"], confidence="estimated") for p in pit]
    spawn = annotate_spawn(positions,start_line_s_m=config.get('start_line_s_m',0),
                           control_line_s_m=config.get('control_line_s_m',0))
    data = dict(schema_version=1, circuit_id="sochi-2021", historical_epoch="2021-09-26", units="m",
                official_length_m=5848.0, origin_wgs84=list(origin), direction="clockwise",
                main=dict(closed=True, stations=stations), pit=dict(closed=False, stations=pit_stations),
                turns=[dict(id=i + 1, s_m=refined_s[main[index]],
                            source_ids=["osm-main-2021", "fia-map-2021", "reconstruction-2021"])
                       for i, index in enumerate(config["turn_node_indices"])],
                 spawn=spawn)
    output = root / "data/sochi_2021.json"
    _atomic_write(output, json.dumps(data, ensure_ascii=False, indent=2).encode())
    track = load_track(output)
    print(json.dumps(dict(output=str(output.relative_to(root)), source_polyline_m=cumulative[-1], measured_length_m=track.main.length_m,
                          official_length_m=5848, delta_m=track.main.length_m - 5848, pit_m=track.pit.length_m,
                          main_stations=len(stations), turns=len(track.turns)), indent=2))
    return data


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    prepare()
