"""Trusted circuit identities; geographic checks are not survey tolerances."""
from dataclasses import dataclass


@dataclass(frozen=True)
class CircuitSpec:
    circuit_id: str
    epoch: str
    official_length_m: float
    turn_count: int
    lon_bounds: tuple[float, float]
    lat_bounds: tuple[float, float]
    direction: str
    owner: str
    scene_name: str
    asset_name: str
    track_path: str
    infrastructure_path: str
    landmarks_path: str
    sources_path: str


_CIRCUITS = {
    "sochi-2021": CircuitSpec(
        circuit_id="sochi-2021", epoch="2021-09-26",
        official_length_m=5848.0, turn_count=18,
        lon_bounds=(39.942, 39.975), lat_bounds=(43.398, 43.417),
        direction="clockwise", owner="sochi_2021", scene_name="SOCHI_2021",
        asset_name="sochi_2021.glb", track_path="data/sochi_2021.json",
        infrastructure_path="data/infrastructure_2021.json",
        landmarks_path="data/landmarks_2021.json", sources_path="data/sources.json",
    ),
    "monza-2026": CircuitSpec(
        circuit_id="monza-2026", epoch="2026-11-29",
        official_length_m=5793.0, turn_count=11,
        lon_bounds=(9.26, 9.31), lat_bounds=(45.60, 45.65),
        direction="clockwise", owner="monza_2026", scene_name="MONZA_2026",
        asset_name="monza_2026.glb", track_path="data/monza_2026/track.json",
        infrastructure_path="data/monza_2026/infrastructure.json",
        landmarks_path="data/monza_2026/landmarks.json",
        sources_path="data/monza_2026/sources.json",
    ),
}


def circuit_spec(circuit_id: str) -> CircuitSpec:
    try:
        return _CIRCUITS[circuit_id]
    except (KeyError, TypeError):
        raise ValueError(f"Unsupported circuit: {circuit_id!r}") from None
