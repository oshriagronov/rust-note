#!/usr/bin/env python3
"""Recompute reported Android process medians from the raw counters."""
import argparse
import json
from math import isclose
from pathlib import Path
from statistics import median


def verify(path):
    data = json.loads(path.read_text())
    if data["schema"] != 1 or not data["samples"] or data["clock_ticks_per_second"] <= 0:
        raise ValueError("Unsupported or empty measurement.")
    for package in data["packages"]:
        rows = []
        for sample in data["samples"]:
            members = [proc for proc in sample["processes"]
                       if proc["name"].split(":", 1)[0] == package]
            if not members:
                raise ValueError(f"Missing samples for {package}.")
            seconds = sum(proc["cpu_ticks_after"] - proc["cpu_ticks_before"] for proc in members)
            seconds /= data["clock_ticks_per_second"]
            row = {
                "cpu_seconds": seconds,
                "cpu_percent_one_core": 100 * seconds / sample["elapsed_seconds"],
                "pss_mib": sum(proc["pss_kib"] for proc in members) / 1024,
                "swap_pss_mib": sum(proc["swap_pss_kib"] for proc in members) / 1024,
            }
            for key, value in row.items():
                if not isclose(value, sample["groups"][package][key], abs_tol=1e-9):
                    raise ValueError(f"Sample does not match raw data for {package} {key}.")
            rows.append(row)
        summary = {key: median(row[key] for row in rows) for key in rows[0]}
        for key, value in summary.items():
            if not isclose(value, data["median_by_package"][package][key], abs_tol=1e-9):
                raise ValueError(f"Median does not match raw data for {package} {key}.")
        print(f"{path.name} {package}: {summary['pss_mib']:.2f} MiB PSS, "
              f"{summary['swap_pss_mib']:.2f} MiB swap PSS, "
              f"{summary['cpu_percent_one_core']:.3f}% of one core ({len(rows)} samples)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", nargs="+", type=Path)
    for report in parser.parse_args().reports:
        try:
            verify(report)
        except (ValueError, OSError, KeyError, TypeError, ZeroDivisionError) as error:
            raise SystemExit(f"{report}: {error}") from error
