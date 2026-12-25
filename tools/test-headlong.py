#!/usr/bin/env python3
"""Check that the headlong program starts, serves a file, and stops when it gets a signal."""

import pathlib
import re
import signal
import subprocess
import sys
import tempfile
import threading
import urllib.request

TOP = pathlib.Path(__file__).resolve().parent.parent
HEADLONG = TOP / "_build" / "bin" / "headlong"


def test_signal(directory, number):
    process = subprocess.Popen([HEADLONG, "--root", directory, "--listen", "127.0.0.1:0"],
                               stderr=subprocess.PIPE, text=True)
    timer = threading.Timer(20, process.kill)
    timer.start()
    try:
        port = re.search(r"listening on 127\.0\.0\.1:(\d+)", process.stderr.readline()).group(1)
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/a.txt") as response:
            assert response.read() == b"text"
        process.send_signal(number)
        rest = process.stderr.read()
        assert process.wait() == 0, f"exit status is {process.returncode}"
        assert "stopped" in rest, rest
    finally:
        process.kill()
        timer.cancel()
    print(f"{number.name}: passed")


def main():
    with tempfile.TemporaryDirectory() as directory:
        (pathlib.Path(directory) / "a.txt").write_text("text")
        for number in (signal.SIGTERM, signal.SIGINT):
            test_signal(directory, number)


if __name__ == "__main__":
    sys.exit(main())
