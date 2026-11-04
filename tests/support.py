"""Test fixtures, never a source of real circuit geometry."""
import importlib


def require_module(name):
    try:
        return importlib.import_module(name)
    except ModuleNotFoundError as exc:
        raise AssertionError(f"Required implementation is missing: {name}") from exc


def synthetic_track():
    # Hand-derived clockwise 1600 x 1324 rectangle, perimeter 5848 m.
    positions = [(0, 0, 0), (0, 1324, 0), (1600, 1324, 0), (1600, 0, 0), (0, 0, 0)]
    station = lambda p: dict(position_enu=list(p), left_width_m=7.0, right_width_m=7.0,
                            bank_deg=0.0, source_ids=["synthetic-fixture"], confidence="estimated")
    return dict(schema_version=1, circuit_id="sochi-2021", historical_epoch="2021-09-26",
                units="m", official_length_m=5848.0, origin_wgs84=[39.968, 43.410, 0.0],
                direction="clockwise", main=dict(closed=True, stations=[station(p) for p in positions]),
                pit=dict(closed=False, stations=[station((10, 10, 0)), station((10, 50, 0))]),
                turns=[dict(id=i, s_m=float(i * 250), source_ids=["synthetic-fixture"]) for i in range(1, 19)],
                spawn=dict(position_enu=[0, 10, 0], forward_enu=[0, 1, 0]))
