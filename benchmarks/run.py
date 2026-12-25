#!/usr/bin/env python3
"""Measure the server and write a table of the results, in Markdown, to standard output.

Build the server first:

  deft build http-benchmark-server
  benchmarks/run.py > benchmarks/results/NAME.md

Each combination of workload, keep-alive and number of connections is run several times, each
with a new server process, and the median of each measurement is shown. The repetitions are
spread over the whole run, so that something else using the machine for a while affects as few
as possible. The load generator, load.c, runs on the same machine, so it competes with the server
for processors.
"""

import argparse
import http.client
import os
import pathlib
import platform
import resource
import statistics
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
SERVER = ROOT / "_build/bin/http-benchmark-server"

# Name, path, bytes to POST
WORKLOADS = [
    ("13 byte plaintext", "/plaintext", 0),
    ("Small JSON", "/json", 0),
    ("10 KB body", "/10k", 0),
    ("1 MB body", "/1m", 0),
    ("100 KB POST", "/upload", 100 * 1024),
    ("10 KB file", "/files/10k", 0),
    ("1 MB file", "/files/1m", 0),
]


def allocated(port):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
    connection.request("GET", "/allocated", headers={"Connection": "close"})
    return int(connection.getresponse().read())


def cpu_seconds(pid):
    """User and system time used by a process so far, or None if /proc isn't available."""
    try:
        fields = open(f"/proc/{pid}/stat").read().rpartition(")")[2].split()
    except OSError:
        return None
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def measure(directory, load, path, post_bytes, connections, keep_alive, warmup, seconds):
    server = subprocess.Popen([SERVER, "127.0.0.1:0", directory], stdout=subprocess.PIPE, text=True)
    try:
        port = int(server.stdout.readline())

        def run(warmup, seconds):
            output = subprocess.check_output(
                [load, str(port), path, str(connections), str(int(keep_alive)),
                 str(post_bytes), str(warmup), str(seconds)], text=True)
            return [float(field) for field in output.split()]

        # These include the load generator's own warmup, so measure them without one, after a
        # separate run that starts the threads.
        run(0, warmup)
        bytes_before, cpu_before = allocated(port), cpu_seconds(server.pid)
        requests, errors, elapsed, p50, p99 = run(0, seconds)
        bytes_after, cpu_after = allocated(port), cpu_seconds(server.pid)
        return {
            "rate": requests / elapsed,
            "p50": p50 / 1000,
            "p99": p99 / 1000,
            "cpu": None if cpu_before is None
                   else (cpu_after - cpu_before) / max(requests, 1) * 1e6,
            "bytes": (bytes_after - bytes_before) / max(requests, 1),
            "errors": int(errors),
        }
    finally:
        server.kill()
        server.wait()


def output_of(*command):
    try:
        return subprocess.check_output(command, cwd=ROOT, text=True,
                                       stderr=subprocess.STDOUT).strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


def main():
    parser = argparse.ArgumentParser(description=__doc__.partition("\n")[0])
    parser.add_argument("--warmup", type=float, default=0.3, help="seconds")
    parser.add_argument("--seconds", type=float, default=0.7, help="for each measurement")
    parser.add_argument("--repeat", type=int, default=3)
    parser.add_argument("--connections", type=int, nargs="*", default=[1, 64, 1000])
    options = parser.parse_args()

    # Each connection needs a descriptor in the server and in the load generator, and the server
    # needs another for each file that it's sending.
    _, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
    wanted = 2 * max(options.connections) + 100
    if hard != resource.RLIM_INFINITY:
        wanted = min(wanted, hard)
    resource.setrlimit(resource.RLIMIT_NOFILE, (wanted, hard))

    dirty = output_of("git", "status", "--porcelain", "--untracked-files=no")
    print("* Commit:", output_of("git", "rev-parse", "--short", "HEAD")
          + (" with uncommitted changes" if dirty else ""))
    print("* Compiler:", output_of("dylan-compiler", "-version"))
    print(f"* System: {platform.system()} {platform.release()}, {platform.machine()}, "
          f"{os.cpu_count()} processors")
    print(f"* Median of {options.repeat} runs of {options.seconds:g} seconds")
    print()
    print("| Workload | Keep-alive | Connections | Requests/s | Lowest-highest | p50 ms | p99 ms "
          "| Server CPU µs/request | Bytes allocated/request | Errors |")
    print("|---|---|--:|--:|--:|--:|--:|--:|--:|--:|")
    with tempfile.TemporaryDirectory() as directory:
        load = os.path.join(directory, "load")
        for name, size in (("10k", 10 * 1024), ("1m", 1024 * 1024)):
            pathlib.Path(directory, name).write_bytes(b"x" * size)
        subprocess.check_call(["cc", "-O2", "-D_GNU_SOURCE", "-o", load,
                               ROOT / "benchmarks/load.c"])
        rows = [(workload, keep_alive, connections)
                for workload in WORKLOADS
                for keep_alive in (True, False)
                for connections in options.connections]
        results = {row: [] for row in rows}
        for _ in range(options.repeat):
            for row in rows:
                (_, path, post_bytes), keep_alive, connections = row
                results[row].append(measure(directory, load, path, post_bytes, connections,
                                            keep_alive, options.warmup, options.seconds))
    for (workload, keep_alive, connections), runs in results.items():
        def median(key):
            return statistics.median(run[key] for run in runs)
        rates = [run["rate"] for run in runs]
        cpu = "" if runs[0]["cpu"] is None else f"{median('cpu'):.0f}"
        print(f"| {workload[0]} | {'yes' if keep_alive else 'no'} | {connections} "
              f"| {median('rate'):,.0f} | {min(rates):,.0f}-{max(rates):,.0f} "
              f"| {median('p50'):.2f} | {median('p99'):.2f} "
              f"| {cpu} | {median('bytes'):,.0f} | {sum(run['errors'] for run in runs)} |")


if __name__ == "__main__":
    main()
