import csv
from pathlib import Path
import subprocess
import sys
import time

from launch_common import apps, shell

root = Path(__file__).parent
cases = {
    "Goodnotes": ("goodnotes", (711, 620), (1764, 48)),
    "Rust Note": ("rust", (810, 640), (76, 76)),
    "Notability": ("notability", (950, 1470), (100, 100)),
}

def pixels(png):
    return subprocess.run(["magick", "-", "-resize", "160x100!", "-colorspace", "gray",
                           "-depth", "8", "gray:-"], input=png, capture_output=True,
                          check=True, timeout=10).stdout

def frame():
    return pixels(subprocess.check_output(["adb", "exec-out", "screencap", "-p"], timeout=10))

def distance(left, right):
    return sum(abs(a - b) for a, b in zip(left, right, strict=True)) / len(left)

def tap(point):
    shell("input", "tap", *(str(value) for value in point))

def library(app, reference):
    if app == "Goodnotes":
        tap((64, 48))
        time.sleep(.6)
        if distance(frame(), reference) > 12:
            tap((1280, 1272))
            time.sleep(.6)
    return distance(frame(), reference)

if __name__ == "__main__":
    with (root / "pdf_open.csv").open("w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["app", "trial", "result", "last_nonmatching_capture_start_ms", "first_matching_capture_end_ms", "first_matching_capture_duration_ms", "editor_distance"])
        for app, (key, open_point, close_point) in cases.items():
            before = pixels((root / f"{key}-library.png").read_bytes())
            after = pixels((root / f"{key}-editor.png").read_bytes())
            if distance(before, after) <= 18:
                raise RuntimeError(f"Reference screens are too similar for {app}")
            if len(sys.argv) > 1 and app not in sys.argv[1:]:
                continue
            shell("am", "start", "-W", "-n", apps[app])
            time.sleep(2)
            for trial in range(1, 11):
                mismatch = library(app, before)
                if mismatch > (23 if app == "Notability" else 12):
                    writer.writerow([app, trial, "library_unverified", "", "", "", round(mismatch, 1)])
                    file.flush()
                    break
                started = time.monotonic()
                if app == "Goodnotes":
                    x, y = open_point
                    shell(f"input tap {x} {y}; input tap {x} {y}")
                else:
                    tap(open_point)
                lower = 0
                while True:
                    capture_started = time.monotonic()
                    current = frame()
                    completed = time.monotonic()
                    dist = distance(current, after)
                    if dist < 12 and distance(current, before) > 15:
                        row = [app, trial, "matched", round((lower-started)*1000) if lower else 0,
                               round((completed-started)*1000), round((completed-capture_started)*1000),
                               round(dist, 1)]
                        break
                    lower = capture_started
                    if completed - started > 6:
                        row = [app, trial, "editor_unverified", "", "", "", round(dist, 1)]
                        break
                writer.writerow(row)
                file.flush()
                if row[2] != "matched":
                    break
                time.sleep(.45)
                tap(close_point)
                time.sleep(.65)
