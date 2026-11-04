"""Execute only Blender suites, and make failures/empty suites fail the process."""
import argparse
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--pattern", default="test_*.py")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    suite = unittest.defaultTestLoader.discover(str(ROOT / "tests/blender"), pattern=args.pattern)
    count = suite.countTestCases()
    if not count:
        raise RuntimeError("BLENDER TESTS: FAILED — zero tests discovered")
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if not result.wasSuccessful():
        raise RuntimeError(f"BLENDER TESTS: FAILED ({count} tests)")
    print(f"BLENDER TESTS: PASSED ({count} tests)")
