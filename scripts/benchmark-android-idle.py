#!/usr/bin/env python3
"""Measure foreground idle CPU time and PSS on an Android device."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
from statistics import median
import subprocess
import time


def shell(*args):
    return subprocess.check_output(["adb", "shell", *args], text=True, timeout=30)


def foreground():
    matches = set(re.findall(r"topResumedActivity=ActivityRecord\{\S+ u\d+ (\S+)",
                             shell("dumpsys", "activity", "activities")))
    if len(matches) != 1:
        raise ValueError("Expected one foreground activity. Unlock the tablet and open the app full-screen.")
    return matches.pop()


def snapshot(packages):
    processes = {}
    for line in shell("ps", "-A", "-o", "PID,NAME").splitlines()[1:]:
        pid, name = line.split(maxsplit=1)
        if name.split(":", 1)[0] in packages:
            processes[pid] = name
    if {name.split(":", 1)[0] for name in processes.values()} != set(packages):
        raise ValueError("A requested process group is missing.")
    start = time.monotonic()
    stats = shell("cat", *(f"/proc/{pid}/stat" for pid in processes))
    timestamp = (start + time.monotonic()) / 2
    sampled = {}
    for line in stats.splitlines():
        pid = line.split(" ", 1)[0]
        fields = line.rsplit(") ", 1)[1].split()
        sampled[pid] = (processes[pid], int(fields[19]), int(fields[11]) + int(fields[12]))
    if sampled.keys() != processes.keys():
        raise ValueError("Process set changed while reading CPU counters.")
    return timestamp, sampled


def identities(processes):
    return {pid: proc[:2] for pid, proc in processes.items()}


def sample(activity, packages, seconds, hz):
    if foreground() != activity:
        raise ValueError("Foreground activity changed before measurement.")
    start, before = snapshot(packages)
    time.sleep(seconds)
    end, after = snapshot(packages)
    if identities(before) != identities(after):
        raise ValueError("Process set changed during CPU sampling.")
    rows = []
    for pid, (name, birth, ticks) in after.items():
        earlier_ticks = before[pid][2]
        memory = re.search(r"TOTAL PSS:\s*(\d+).*?TOTAL SWAP PSS:\s*(\d+)",
                           shell("dumpsys", "meminfo", "-s", pid))
        if ticks < earlier_ticks or not memory:
            raise ValueError(f"CPU counters or PSS unavailable for PID {pid}.")
        rows.append({"pid": int(pid), "name": name, "start_ticks": birth,
                     "cpu_ticks_before": earlier_ticks, "cpu_ticks_after": ticks,
                     "pss_kib": int(memory[1]), "swap_pss_kib": int(memory[2])})
    if foreground() != activity or identities(snapshot(packages)[1]) != identities(after):
        raise ValueError("Foreground activity or process set changed during sampling.")
    elapsed = end - start
    groups = {}
    for package in packages:
        members = [row for row in rows if row["name"].split(":", 1)[0] == package]
        cpu_seconds = sum(row["cpu_ticks_after"] - row["cpu_ticks_before"] for row in members) / hz
        groups[package] = {"cpu_seconds": cpu_seconds,
                           "cpu_percent_one_core": 100 * cpu_seconds / elapsed,
                           "pss_mib": sum(row["pss_kib"] for row in members) / 1024,
                           "swap_pss_mib": sum(row["swap_pss_kib"] for row in members) / 1024}
    return {"elapsed_seconds": elapsed, "processes": rows, "groups": groups}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", help="App package name")
    parser.add_argument("--host-package", help="Separate process group for a browser-hosted app")
    parser.add_argument("--scenario", required=True, help="Description of the visible idle screen")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--settle", type=int, default=15)
    parser.add_argument("--seconds", type=int, default=15)
    parser.add_argument("--samples", type=int, default=3)
    args = parser.parse_args()
    packages = [args.package] + ([args.host_package] if args.host_package else [])
    if len(set(packages)) != len(packages) or any(not re.fullmatch(r"[\w.]+", pkg) for pkg in packages):
        parser.error("Provide distinct Android package names.")
    if args.settle < 0 or min(args.seconds, args.samples) < 1:
        parser.error("Use a nonnegative settle time and positive sample duration and count.")
    activity = foreground()
    if activity.split("/", 1)[0] != packages[-1]:
        parser.error("Open the requested app and leave the benchmark screen visible.")
    if args.output.exists():
        parser.error("Choose a new output filename.")
    hz = int(shell("getconf", "CLK_TCK"))
    versions = {}
    for pkg in packages:
        info = shell("dumpsys", "package", pkg)
        name = re.search(r"\bversionName=([^\r\n]+)", info)
        code = re.search(r"\bversionCode=(\d+)", info)
        if not name or not code:
            raise ValueError(f"Version unavailable for {pkg}.")
        versions[pkg] = {"version_name": name[1].strip(), "version_code": int(code[1])}
    result = {
        "schema": 1, "timestamp_utc": datetime.now(timezone.utc).isoformat(),
        "scenario": args.scenario, "foreground_activity": activity, "packages": versions,
        "device": {key: shell("getprop", prop).strip() for key, prop in (
            ("model", "ro.product.model"), ("android", "ro.build.version.release"),
            ("build", "ro.build.version.incremental"))},
        "wifi_enabled": shell("settings", "get", "global", "wifi_on").strip(),
        "display": shell("wm", "size").strip(), "clock_ticks_per_second": hz,
        "settle_seconds": args.settle, "target_sample_seconds": args.seconds,
        "samples": [],
    }
    print(f"Settling {args.package} for {args.settle} s. Leave the screen untouched.", flush=True)
    time.sleep(args.settle)
    for index in range(args.samples):
        result["samples"].append(sample(activity, packages, args.seconds, hz))
        print(f"Recorded sample {index + 1}/{args.samples}.", flush=True)
    result["median_by_package"] = {
        pkg: {key: median(row["groups"][pkg][key] for row in result["samples"])
              for key in result["samples"][0]["groups"][pkg]}
        for pkg in packages
    }
    with args.output.open("x") as output:
        json.dump(result, output, indent=2)
        output.write("\n")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(str(error)) from error
