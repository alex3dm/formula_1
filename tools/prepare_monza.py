"""Offline preparation of approved Monza OSM versions and authored estimates."""
from datetime import datetime
import json
import math
from pathlib import Path

from tools.fetch_sources import _atomic_write, audit_sources
from tools.prepare_track import _profile, rotate_closed
from tools.track.circuits import circuit_spec
from tools.track.curves import refine_centerline
from tools.track.geo import to_enu
from tools.track.model import load_track
from tools.track.monza_heightmap import HEIGHTMAP_PATH, load_heightmap
from tools.track.monza_profile import HEIGHT_SOURCE_ID, build_route_profiles, elevation_near

ROOT = Path(__file__).resolve().parents[1]
SPEC = circuit_spec("monza-2026")


def ordered_route(raw: dict, way_sequence: list[dict], origin: tuple, *, closed: bool) -> list[tuple]:
    """Join explicitly oriented ways at shared IDs, never by nearest positions."""
    cutoff = datetime.fromisoformat(SPEC.epoch + "T00:00:00Z")
    if raw.get("historical_epoch") != SPEC.epoch + "T00:00:00Z":
        raise ValueError("Not the accepted Monza snapshot")
    if not way_sequence or not isinstance(closed, bool):
        raise ValueError("An explicit route and closure policy are required")
    try:
        nodes = {e["id"]: e for e in raw["elements"] if e["type"] == "node"}
        ways = {e["id"]: e for e in raw["elements"] if e["type"] == "way"}
        joined = []
        used = set()
        for part in way_sequence:
            wid = part["way_id"]
            if wid in used or not isinstance(part["reverse"], bool):
                raise ValueError("Duplicate way or ambiguous orientation")
            used.add(wid)
            way = ways[wid]
            if way.get("visible") is False or datetime.fromisoformat(way["timestamp"]) > cutoff:
                raise ValueError("Way did not exist at the accepted epoch")
            ids = list(reversed(way["nodes"])) if part["reverse"] else list(way["nodes"])
            if len(ids) < 2:
                raise ValueError("Degenerate way")
            if joined and joined[-1] != ids[0]:
                raise ValueError("Disconnected ways: shared endpoint ID required")
            joined.extend(ids[1:] if joined else ids)
        if (joined[0] == joined[-1]) != closed or len(joined) < (4 if closed else 2):
            raise ValueError("Route closure differs from accepted configuration")
        result = []
        for nid in joined:
            node = nodes[nid]
            if node.get("visible") is False or datetime.fromisoformat(node["timestamp"]) > cutoff:
                raise ValueError("Missing or historically invalid node")
            lon, lat = node["lon"], node["lat"]
            if not (SPEC.lon_bounds[0] <= lon <= SPEC.lon_bounds[1] and
                    SPEC.lat_bounds[0] <= lat <= SPEC.lat_bounds[1]):
                raise ValueError("Coordinates outside Monza; check longitude/latitude")
            east, north, _ = to_enu(lon, lat, 0, origin)
            point = (east, north, 0.0)  # Keep OSM alignment separate from the fitted elevations.
            if result and math.dist(result[-1], point) < 1e-7:
                raise ValueError("Consecutive duplicate route positions")
            result.append(point)
        return result
    except (KeyError, TypeError) as exc:
        raise ValueError(f"Invalid Monza route source: {exc}") from exc


def _write(path: Path, document: dict) -> None:
    if path.is_symlink():
        raise ValueError(f"Refusing symlink data output: {path}")
    if path.exists():
        previous = json.loads(path.read_text())
        if previous.get("circuit_id") != SPEC.circuit_id:
            raise FileExistsError(f"Refusing foreign data output: {path}")
    _atomic_write(path, (json.dumps(document, ensure_ascii=False, indent=2) + "\n").encode())


def prepare(root: Path = ROOT) -> dict:
    root = Path(root)
    directory = root / "data/monza_2026"
    read = lambda path: json.loads((root / path).read_text())
    config = read("data/monza_2026/reconstruction.json")
    sources = read("data/monza_2026/sources.json")
    errors = audit_sources(sources, root, circuit_id=SPEC.circuit_id)
    if errors:
        raise ValueError("; ".join(errors))
    if config.get("circuit_id") != SPEC.circuit_id or config.get("historical_epoch") != SPEC.epoch:
        raise ValueError("Wrong reconstruction identity")
    origin = tuple(config["origin_wgs84"])
    heightmap = load_heightmap(root / HEIGHTMAP_PATH)
    if heightmap.origin_wgs84 != origin:
        raise ValueError("Monza elevation grid and OSM origin do not agree")
    raw_main = read("data/raw/monza_2026/osm-main.json")
    raw_pit = read("data/raw/monza_2026/osm-pit.json")
    original_main = ordered_route(raw_main, config["main_sequence"], origin, closed=True)
    original_pit = ordered_route(raw_pit, config["pit_sequence"], origin, closed=False)
    main, _ = rotate_closed(original_main, config["control_segment_index"],
                            config["control_segment_fraction"])
    flat_main, _ = refine_centerline(main, closed=True, spacing_m=1, envelope_m=.5)
    flat_pit, _ = refine_centerline(original_pit, closed=False, spacing_m=1, envelope_m=.5)
    main, pit = build_route_profiles(flat_main, flat_pit, heightmap)
    distances = {}
    distance = planar_distance = 0.0
    stations = []
    for i, point in enumerate(main):
        distances.setdefault(point[:2], (i, distance))
        width = _profile(config["width_profile"], "width_m", planar_distance)
        stations.append(dict(position_enu=list(point), left_width_m=width/2, right_width_m=width/2,
                             bank_deg=0, source_ids=["monza-osm-main-2026", "monza-reconstruction-2026", HEIGHT_SOURCE_ID],
                             confidence="estimated"))
        if i + 1 < len(main):
            distance += math.dist(point, main[i+1])
            planar_distance += math.dist(flat_main[i], flat_main[i+1])
    stations[-1] = dict(stations[0])
    pit_stations = [
        dict(position_enu=list(point), left_width_m=config["pit_width_m"]/2,
             right_width_m=config["pit_width_m"]/2, bank_deg=0,
             source_ids=["monza-osm-pit-2026", "monza-reconstruction-2026", HEIGHT_SOURCE_ID], confidence="estimated")
        for point in pit]
    nodes = {e["id"]: e for e in raw_main["elements"] if e["type"] == "node"}

    def retained_point(node_id):
        node = nodes[node_id]
        return to_enu(node["lon"], node["lat"], 0, origin)[:2]

    original_index, start_s = distances[retained_point(config["start_light_node_id"])]
    start = main[original_index]
    forward = tuple(b-a for a,b in zip(main[original_index-1], main[original_index+1]))
    norm = math.sqrt(sum(v*v for v in forward))
    document = dict(
        schema_version=1, circuit_id=SPEC.circuit_id, historical_epoch=SPEC.epoch, units="m",
        official_length_m=SPEC.official_length_m, origin_wgs84=list(origin), direction=SPEC.direction,
        main=dict(closed=True, stations=stations), pit=dict(closed=False, stations=pit_stations),
        turns=[dict(id=i+1, s_m=distances[retained_point(nid)][1],
                    source_ids=["monza-osm-main-2026", "monza-reconstruction-2026", HEIGHT_SOURCE_ID])
               for i,nid in enumerate(config["turn_node_ids"])],
        spawn=dict(position_enu=list(start), forward_enu=[v/norm for v in forward],
                   start_line_s_m=start_s, control_line_s_m=0.0,
                   source_ids=["monza-reconstruction-2026", HEIGHT_SOURCE_ID], confidence="estimated"))

    raw_environment = read("data/raw/monza_2026/osm-environment.json")
    landmarks = []
    for definition in config["landmark_definitions"]:
        wid = definition["way_id"]
        footprint = ordered_route(raw_environment, [{"way_id":wid,"reverse":False}], origin, closed=True)[:-1]
        x, y = ((min(p[i] for p in footprint) + max(p[i] for p in footprint)) / 2 for i in (0, 1))
        if definition["id"] in {"monza_pit_building", "monza_building_194458105", "monza_building_219396377"}:
            base = elevation_near(pit, x, y)
        elif definition["id"] == "monza_main_grandstand":
            base = elevation_near(main, x, y)
        else:
            base = heightmap.sample(x, y)
        landmarks.append(dict(
            id=definition["id"], kind=definition["kind"], position_enu=[x, y, base],
            footprint_enu=[[p[0], p[1], base] for p in footprint], height_m=definition["height_m"],
            source_ids=["monza-osm-environment-2026", "monza-reconstruction-2026", HEIGHT_SOURCE_ID],
            confidence="estimated", reference_urls=[f"https://www.openstreetmap.org/way/{wid}/history"],
            evidence="Retained OSM footprint; shell, height and visual detail estimated, not surveyed."))
    _write(directory / "track.json", document)
    load_track(directory / "track.json")
    _write(directory / "landmarks.json", dict(schema_version=1, circuit_id=SPEC.circuit_id,
                                             historical_epoch=SPEC.epoch, landmarks=landmarks))
    return document


if __name__ == "__main__":
    data = prepare()
    track = load_track(ROOT / SPEC.track_path)
    print(json.dumps(dict(circuit_id=data["circuit_id"], official_length_m=5793,
                          measured_length_m=track.main.length_m, pit_length_m=track.pit.length_m,
                          turns=len(track.turns)), indent=2))
