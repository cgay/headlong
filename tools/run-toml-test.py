#!/usr/bin/env python3
"""Run the TOML project's conformance tests on the toml library.

First get a copy of https://github.com/toml-lang/toml-test and build the decoder:

    git clone https://github.com/toml-lang/toml-test
    deft build toml-decoder
    tools/run-toml-test.py toml-test

This does the same as the project's own test runner, without needing Go.
"""

import argparse
import concurrent.futures
import datetime
import json
import math
import pathlib
import subprocess
import sys

TOP = pathlib.Path(__file__).resolve().parent.parent
DECODER = TOP / "_build" / "bin" / "toml-decoder"

# Tests that are expected to fail, and why.
EXPECTED_FAILURES = {
    "valid/integer/long.toml": "an <integer> in Dylan has 62 bits, not 64",
}


def convert(tagged):
    """Convert tagged JSON to something that can be compared."""
    if isinstance(tagged, list):
        return [convert(item) for item in tagged]
    if set(tagged) == {"type", "value"} and isinstance(tagged["type"], str):
        kind, value = tagged["type"], tagged["value"]
        if kind == "float":
            number = float.fromhex(value) if "0x" in value else float(value)
            value = "nan" if math.isnan(number) else number
        elif kind == "integer":
            value = int(value)
        elif kind == "datetime":
            value = datetime.datetime.fromisoformat(value)
        elif kind == "datetime-local":
            value = datetime.datetime.fromisoformat(value)
        elif kind == "date-local":
            value = datetime.date.fromisoformat(value)
        elif kind == "time-local":
            value = datetime.time.fromisoformat(value)
        return (kind, value)
    return {key: convert(value) for key, value in tagged.items()}


def run_test(directory, name):
    """Return a description of what is wrong, or None."""
    path = directory / name
    result = subprocess.run([DECODER], input=path.read_bytes(), capture_output=True, timeout=10)
    if name.startswith("invalid/"):
        if result.returncode == 1 and result.stderr.startswith(b"line "):
            return None
        return f"expected an error but got status {result.returncode}: {result.stdout[:200]}"
    if result.returncode != 0:
        return result.stderr.decode(errors="replace").strip()[:200]
    actual = json.loads(result.stdout)
    expected = json.loads(path.with_suffix(".json").read_text())
    if convert(actual) != convert(expected):
        return f"expected {expected}\n    but got {actual}"
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("directory", type=pathlib.Path, help="the copy of toml-test")
    args = parser.parse_args()
    tests = args.directory / "tests"
    names = [name for name in (tests / "files-toml-1.1.0").read_text().split()
             if name.endswith(".toml")]
    with concurrent.futures.ThreadPoolExecutor() as executor:
        problems = list(executor.map(lambda name: run_test(tests, name), names))
    failures = 0
    for name, problem in zip(names, problems):
        if name in EXPECTED_FAILURES:
            if problem is None:
                print(f"{name}: passed, but was expected to fail")
                failures += 1
        elif problem is not None:
            print(f"{name}: {problem}")
            failures += 1
    print(f"Ran {len(names)} tests: {failures} failed, and"
          f" {len(EXPECTED_FAILURES)} are expected to fail")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
