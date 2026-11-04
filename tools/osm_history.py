"""Reconstruct an OSM way at an epoch using independently versioned nodes.

Uses the official read-only OSM API, at most two concurrent requests, and an
offline cache. A historical way with current node positions is NOT historical
geometry; node versions must be selected as well.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
import hashlib
import json
from pathlib import Path
import urllib.error
import urllib.request
from tools.fetch_sources import _atomic_write

API = "https://api.openstreetmap.org/api/0.6"


def select_at(versions: list[dict], epoch: str) -> dict:
    cutoff = datetime.fromisoformat(epoch)
    candidates = [v for v in versions if datetime.fromisoformat(v["timestamp"]) <= cutoff]
    if not candidates:
        raise ValueError("Object did not exist at the requested epoch")
    result = max(candidates, key=lambda v: (v["timestamp"], v.get("version", 0)))
    if result.get("visible") is False:
        raise ValueError("Object was deleted at the requested epoch")
    return result


def _get_json(url: str, cache_dir: Path) -> dict:
    path = cache_dir / (hashlib.sha256(url.encode()).hexdigest() + ".json")
    if path.is_symlink():
        raise RuntimeError("Refusing symlink source cache")
    if path.is_file():
        return json.loads(path.read_bytes())
    request = urllib.request.Request(url, headers={"User-Agent": "Sochi2021-AssetResearch/1.0"})
    try:
        with urllib.request.urlopen(request, timeout=35) as response:
            raw = response.read(20_000_001)
        if len(raw) > 20_000_000:
            raise ValueError("Source exceeds 20 MB limit")
        data = json.loads(raw)
        if not isinstance(data.get("elements"), list):
            raise ValueError("Invalid OSM API response")
    except (OSError, ValueError) as exc:
        if isinstance(exc, urllib.error.HTTPError):
            exc.close()
        raise RuntimeError(f"OSM API unavailable: {url}: {exc}") from exc
    _atomic_write(path, raw)
    return data


def fetch_osm_way_at(way_id: int, epoch: str, cache_dir: Path) -> dict:
    way_id = int(way_id)
    if way_id <= 0:
        raise ValueError("Invalid OSM way ID")
    cache_dir = Path(cache_dir)
    history_url = f"{API}/way/{way_id}/history.json"
    way = dict(select_at(_get_json(history_url, cache_dir)["elements"], epoch))
    ids = list(dict.fromkeys(way["nodes"]))
    current_url = f"{API}/nodes.json?nodes=" + ",".join(map(str, ids))
    current = {n["id"]: n for n in _get_json(current_url, cache_dir)["elements"]}
    def resolve(node_id):
        node = current.get(node_id)
        if node and node.get("visible") is not False and node["timestamp"] <= epoch:
            return node
        return select_at(_get_json(f"{API}/node/{node_id}/history.json", cache_dir)["elements"], epoch)
    with ThreadPoolExecutor(max_workers=2) as pool:
        nodes = dict(zip(ids, pool.map(resolve, ids)))
    way["geometry"] = [dict(lon=nodes[i]["lon"], lat=nodes[i]["lat"]) for i in way["nodes"]]
    return dict(version="0.6", generator="OSM way-and-node historical version reconstruction",
                historical_epoch=epoch, copyright="OpenStreetMap contributors",
                license="https://opendatacommons.org/licenses/odbl/1-0/",
                source_way_url=history_url, elements=[*nodes.values(), way])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--way", type=int, required=True)
    parser.add_argument("--epoch", default="2021-09-26T00:00:00Z")
    parser.add_argument("--cache-dir", type=Path, default=Path("data/raw/osm-history"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        data = fetch_osm_way_at(args.way, args.epoch, args.cache_dir)
        _atomic_write(args.output, json.dumps(data, ensure_ascii=False, indent=2).encode())
    except (RuntimeError, ValueError, OSError) as exc:
        parser.exit(1, f"SOURCE BLOCKED: {exc}\n")
    way = data["elements"][-1]
    print(json.dumps(dict(output=str(args.output), way=way["id"], version=way["version"],
                         nodes=len(way["nodes"]), closed=way["nodes"][0] == way["nodes"][-1]), indent=2))


if __name__ == "__main__":
    main()
