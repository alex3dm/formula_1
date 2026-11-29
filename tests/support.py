"""Test fixtures, never a source of real circuit geometry."""
import importlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


CONFIG_READER = '''extends SceneTree
func _initialize() -> void:
\tvar config := ConfigFile.new()
\tif config.load(OS.get_cmdline_user_args()[0]) != OK:
\t\tquit(1)
\t\treturn
\tvar result := {}
\tfor section in config.get_sections():
\t\tresult[section] = {}
\t\tfor key in config.get_section_keys(section):
\t\t\tresult[section][key] = config.get_value(section,key)
\tprint("CONFIG_JSON: ",JSON.stringify(result))
\tquit(0)
'''


def read_godot_config(root: Path, path: Path) -> dict:
    godot = os.environ.get("GODOT") or shutil.which("godot")
    if not godot and Path("/Applications/Godot.app/Contents/MacOS/Godot").is_file():
        godot = "/Applications/Godot.app/Contents/MacOS/Godot"
    if not godot:
        raise unittest.SkipTest("Godot required to parse ConfigFile; SDK is not required")
    with tempfile.TemporaryDirectory() as directory:
        script = Path(directory) / "read_config.gd"
        script.write_text(CONFIG_READER)
        result = subprocess.run([godot, "--headless", "--path", str(root / "godot"),
                                 "--script", str(script), "--", str(path)],
                                cwd=root, capture_output=True, text=True, timeout=20)
    errors = require_module("tools.verify").check_process(result.returncode, result.stdout, result.stderr)
    if errors:
        raise AssertionError(errors)
    rows = [line.removeprefix("CONFIG_JSON: ") for line in result.stdout.splitlines()
            if line.startswith("CONFIG_JSON: ")]
    if len(rows) != 1:
        raise AssertionError(result.stdout + result.stderr)
    return json.loads(rows[0])


def require_module(name):
    try:
        return importlib.import_module(name)
    except ModuleNotFoundError as exc:
        raise AssertionError(f"Required implementation is missing: {name}") from exc


def synthetic_track(circuit_id="sochi-2021"):
    # Hand-derived clockwise 1600 x 1324 rectangle, perimeter 5848 m.
    positions = [(0, 0, 0), (0, 1324, 0), (1600, 1324, 0), (1600, 0, 0), (0, 0, 0)]
    station = lambda p: dict(position_enu=list(p), left_width_m=7.0, right_width_m=7.0,
                            bank_deg=0.0, source_ids=["synthetic-fixture"], confidence="estimated")
    data = dict(schema_version=1, circuit_id="sochi-2021", historical_epoch="2021-09-26",
                units="m", official_length_m=5848.0, origin_wgs84=[39.968, 43.410, 0.0],
                direction="clockwise", main=dict(closed=True, stations=[station(p) for p in positions]),
                pit=dict(closed=False, stations=[station((10, 10, 0)), station((10, 50, 0))]),
                turns=[dict(id=i, s_m=float(i * 250), source_ids=["synthetic-fixture"]) for i in range(1, 19)],
                 spawn=dict(position_enu=[0, 10, 0], forward_enu=[0, 1, 0]))
    if circuit_id == "monza-2026":
        data.update(circuit_id=circuit_id, historical_epoch="2026-11-29",
                    official_length_m=5793.0, origin_wgs84=[9.28, 45.615, 0])
        positions = [(0, 0, 0), (0, 1296.5, 0), (1600, 1296.5, 0), (1600, 0, 0), (0, 0, 0)]
        data["main"]["stations"] = [station(p) for p in positions]
        data["turns"] = data["turns"][:11]
    elif circuit_id != "sochi-2021":
        raise ValueError("Unknown synthetic circuit")
    return data
