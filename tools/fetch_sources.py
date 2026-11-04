"""Bounded historical-source download and provenance audit. No runtime game network dependency."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import tempfile
import urllib.error
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
MAX_BYTES = 20_000_000


def _decode(raw):
    data = json.loads(raw)
    if not isinstance(data, dict) or data.get("remark") or not isinstance(data.get("elements"), list) or not data["elements"]:
        raise ValueError("Response is not a nonempty successful OSM snapshot")
    return data


def _atomic_write(path, raw):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, prefix=path.name + ".", delete=False) as out:
            temporary = Path(out.name)
            out.write(raw)
        temporary.replace(path)
    finally:
        if temporary and temporary.exists():
            temporary.unlink()


def fetch_snapshot(endpoint: str, query: str, cache_path: Path, *, refresh: bool = False) -> dict:
    cache_path = Path(cache_path)
    meta_path = cache_path.with_suffix(cache_path.suffix + ".meta.json")
    query_hash = hashlib.sha256(query.encode()).hexdigest()
    if cache_path.is_symlink() or meta_path.is_symlink():
        raise RuntimeError("Refusing symlink cache targets")
    if not refresh and cache_path.is_file() and meta_path.is_file():
        meta = json.loads(meta_path.read_text())
        raw = cache_path.read_bytes()
        if meta.get("query_sha256") == query_hash and meta.get("sha256") == hashlib.sha256(raw).hexdigest():
            return _decode(raw)
    if not endpoint.startswith("https://") or '[date:"2021-09-26T' not in query:
        raise RuntimeError("Use HTTPS and an explicit historical 2021-09-26 snapshot query")
    request = urllib.request.Request(endpoint, data=urllib.parse.urlencode({"data": query}).encode(),
                  headers={"User-Agent": "Sochi2021-AssetResearch/1.0", "Content-Type": "application/x-www-form-urlencoded"})
    try:
        with urllib.request.urlopen(request, timeout=75) as response:
            raw = response.read(MAX_BYTES + 1)
        if len(raw) > MAX_BYTES:
            raise ValueError("Source exceeds 20 MB research limit")
        data = _decode(raw)
    except (OSError, ValueError) as exc:
        if isinstance(exc, urllib.error.HTTPError):
            exc.close()
        raise RuntimeError(f"Historical source unavailable or invalid: {exc}") from exc
    meta = dict(endpoint=endpoint, query=query, query_sha256=query_hash, sha256=hashlib.sha256(raw).hexdigest(),
                fetched_at=datetime.now(timezone.utc).isoformat())
    _atomic_write(cache_path, raw)
    _atomic_write(meta_path, json.dumps(meta, ensure_ascii=False, indent=2).encode())
    return data


def audit_sources(catalog: dict, root: Path) -> list[str]:
    errors = []
    root = root.resolve()
    if catalog.get("schema_version") != 1 or not catalog.get("sources"):
        return ["Missing or unsupported source catalog"]
    ids = set()
    for source in catalog["sources"]:
        sid = source.get("id", "<missing>")
        if sid in ids:
            errors.append(f"Duplicate source ID: {sid}")
        ids.add(sid)
        if source.get("usage") != "geometry":
            continue
        required = ("license", "license_url", "url", "local_path", "sha256", "evidence")
        if source.get("review_status") != "approved" or not all(source.get(k) for k in required):
            errors.append(f"{sid}: unreviewed/blocked geometry source")
        if source.get("historical_epoch") != "2021-09-26":
            errors.append(f"{sid}: not a historical 2021 snapshot")
        path = (root / source.get("local_path", "")).resolve()
        if not path.is_relative_to(root) or not path.is_file():
            errors.append(f"{sid}: missing or escaping source path")
        elif hashlib.sha256(path.read_bytes()).hexdigest() != source.get("sha256"):
            errors.append(f"{sid}: source hash mismatch")
    return errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--audit-only", action="store_true")
    parser.add_argument("--endpoint", default="https://overpass-api.de/api/interpreter")
    parser.add_argument("--query-file", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--refresh", action="store_true")
    args = parser.parse_args()
    try:
        if args.audit_only:
            errors = audit_sources(json.loads((ROOT / "data/sources.json").read_text()), ROOT)
            if errors:
                raise ValueError("; ".join(errors))
            print("SOURCES: OK")
        else:
            if not args.query_file or not args.output:
                parser.error("--query-file and --output are required")
            data = fetch_snapshot(args.endpoint, args.query_file.read_text(), args.output, refresh=args.refresh)
            print(json.dumps(dict(elements=len(data["elements"]), output=str(args.output)), indent=2))
    except (ValueError, OSError, RuntimeError) as exc:
        parser.exit(1, f"SOURCE BLOCKED: {exc}\n")


if __name__ == "__main__":
    main()
