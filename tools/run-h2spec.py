#!/usr/bin/env python3
"""Run h2spec, a conformance test for HTTP/2 servers, on the headlong program.

First get a copy of https://github.com/summerwind/h2spec, build it, which needs Go, and build
headlong:

    git clone https://github.com/summerwind/h2spec
    (cd h2spec && go build ./cmd/h2spec)
    deft build headlong
    tools/run-h2spec.py h2spec/h2spec

This needs the openssl program, to make a certificate.
"""

import argparse
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import threading

TOP = pathlib.Path(__file__).resolve().parent.parent
HEADLONG = TOP / "_build" / "bin" / "headlong"

CONFIG = """
[server]
log-level = "info"
http2-direct = HTTP2_DIRECT
[[listener]]
address = "127.0.0.1"
port = 0
certificate = "cert.pem"
key = "key.pem"
[[host]]
[[host.directory]]
url = "/"
path = "site"
"""


def make_files(directory):
    (directory / "site").mkdir()
    (directory / "site" / "index.html").write_text("<p>Hello, world!</p>\n" * 100)
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
                    "-subj", "/CN=localhost", "-keyout", directory / "key.pem",
                    "-out", directory / "cert.pem"],
                   check=True, capture_output=True)


def run_h2spec(h2spec, directory, direct):
    """Return the exit status of h2spec and its output. `direct` is the value of http2-direct."""
    (directory / "config.toml").write_text(CONFIG.replace("HTTP2_DIRECT", direct))
    with open(directory / "log", "w+") as log:
        server = subprocess.Popen([HEADLONG, "--config", directory / "config.toml"],
                                  stderr=subprocess.PIPE, text=True)
        timer = threading.Timer(300, server.kill)
        timer.start()
        try:
            port = None
            while port is None:
                line = server.stderr.readline()
                if not line:
                    sys.exit("headlong didn't start")
                port = re.search(r"listening on 127\.0\.0\.1:(\d+)", line)
            # Read the rest, so that the server never has to wait.
            copier = threading.Thread(target=lambda: log.writelines(server.stderr))
            copier.start()
            result = subprocess.run([h2spec, "--tls", "--insecure", "--host", "127.0.0.1",
                                     "--port", port.group(1)],
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            server.terminate()
            status = server.wait()
            copier.join()
        finally:
            server.kill()
            timer.cancel()
        log.seek(0)
        # Lines that don't start with a level are from a crash.
        errors = [line for line in log if not re.match("[TDIW] ", line)]
    output = result.stdout
    if errors:
        output += "\nheadlong logged errors:\n" + "".join(errors)
    if status != 0:
        output += f"\nheadlong's exit status is {status}\n"
    return result.returncode or status or len(errors), output


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("h2spec", type=pathlib.Path, help="the h2spec program")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as name:
        directory = pathlib.Path(name)
        make_files(directory)
        results = [(direct, *run_h2spec(args.h2spec.resolve(), directory, direct))
                   for direct in ("false", "true")]
    failed = False
    for direct, status, output in results:
        print(f"With http2-direct = {direct}:\n{output}")
        summary = re.search(r"\d+ tests, .*", output)
        if os.environ.get("GITHUB_ACTIONS"):
            # Show the result without having to look for it in the log.
            failures = output[max(output.find("Failures:"), 0):][-3500:] if status else ""
            message = (f"http2-direct = {direct}: "
                       + (summary.group() if summary else "no summary") + "\n" + failures)
            print(f"::{'error' if status else 'notice'}::" + message.strip().replace("\n", "%0A"))
        # Without a summary h2spec didn't finish.
        failed = failed or status != 0 or not summary
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
