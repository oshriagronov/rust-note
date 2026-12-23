"""Recalculate historical pilot statistics from recorded CSV files."""
import csv
from pathlib import Path
from statistics import median

ROOT = Path(__file__).parent
PACKAGES = {
    "Rust Note": "org.rustnote.rust_note",
    "Goodnotes": "com.sec.android.app.sbrowser",
    "Notability": "com.gingerlabs.notability",
}


def rows(filename):
    with (ROOT / filename).open(newline="") as file:
        return list(csv.DictReader(file))


def launches(filename):
    print(f"\n{filename}")
    source = rows(filename)
    for app, package in PACKAGES.items():
        trials = [row for row in source if row["app"] == app]
        values = [int(row["total_time_ms"]) for row in trials if row["launch_state"] == "COLD"
                  and row["activity"].startswith(package + "/")
                  and row["resumed_activity"].startswith(package + "/")]
        print(app, f"{len(values)}/{len(trials)}",
              f"{median(values):g} ms ({min(values)}–{max(values)})" if values else "No accepted runs")


def resource_stats(filename, tick_field, seconds_field, memory_field, cpu):
    print(f"\n{filename}")
    source = [row for row in rows(filename) if row["process_group"]]
    for app, package in sorted({(row["app"], row["process_group"]) for row in source}):
        samples = [row for row in source if row["app"] == app and row["process_group"] == package]
        memory = [int(row[memory_field]) / 1024 for row in samples if row[memory_field]]
        ticks = [cpu(int(row[tick_field]), float(row[seconds_field]))
                 for row in samples if row[tick_field]]
        print(app, package, f"n={len(samples)}",
              f"{median(memory):.2f} MiB PSS" if memory else "No PSS",
              f"{median(ticks):.3f}" if ticks else "No CPU")


if __name__ == "__main__":
    for name in ("launch-pilot.csv", "launch.csv"):
        launches(name)
    resource_stats("idle_resources.csv", "cpu_ticks", "interval_seconds", "pss_kib",
                   lambda ticks, elapsed: ticks / elapsed)
    for name in ("pdf-open-pilot.csv", "pdf_open.csv"):
        print(f"\n{name}")
        source = rows(name)
        for app in PACKAGES:
            accepted = [row for row in source if row["app"] == app and row["result"] == "matched"]
            if accepted:
                lower = median(int(row["last_nonmatching_capture_start_ms"]) for row in accepted)
                upper = median(int(row["first_matching_capture_end_ms"]) for row in accepted)
                print(app, f"n={len(accepted)}", f"{lower:g}–{upper:g} ms")
    for name in ("pdf_scroll.csv", "pdf_scroll_goodnotes.csv"):
        resource_stats(name, "cpu_ticks", "elapsed_seconds", "after_scroll_pss_kib",
                       lambda ticks, elapsed: ticks / 100)
