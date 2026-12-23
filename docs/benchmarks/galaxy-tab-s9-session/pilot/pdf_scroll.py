import csv
import re
import sys
import time

from pdf_open import apps, cases, distance, frame, library, pixels, root, shell, tap
from resources import browser, snapshot

def swipe(reverse=False):
    start, end = (430, 1170) if reverse else (1170, 430)
    shell("input", "swipe", "1280", str(start), "1280", str(end), "350")

selected = sys.argv[1:]
filename = "pdf_scroll_goodnotes.csv" if selected else "pdf_scroll.csv"
with (root / filename).open("w", newline="") as file:
    writer = csv.writer(file)
    writer.writerow(["app", "trial", "process_group", "cpu_ticks", "elapsed_seconds", "after_scroll_pss_kib", "processes_stable", "result"])
    for app, (key, open_point, close_point) in cases.items():
        if selected and app not in selected:
            continue
        before = pixels((root / f"{key}-library.png").read_bytes())
        after = pixels((root / f"{key}-editor.png").read_bytes())
        if not selected:
            shell("am", "start", "-W", "-n", apps[app])
            time.sleep(2)
        if distance(frame(), after) >= 12 and library(app, before) < 23:
            if app == "Goodnotes":
                x, y = open_point
                shell(f"input tap {x} {y}; input tap {x} {y}")
            else:
                tap(open_point)
            time.sleep(1.5)
        if distance(frame(), after) >= 12:
            writer.writerow([app, "", "", "", "", "", "", "first_page_unverified"])
            file.flush()
            continue
        pkg = apps[app].split("/")[0]
        groups = (pkg, browser) if app == "Goodnotes" else (pkg,)
        for trial in range(1, 4):
            first = snapshot(groups)
            started = time.monotonic()
            for _ in range(4):
                swipe()
                time.sleep(.2)
            time.sleep(.3)
            last = snapshot(groups)
            elapsed = time.monotonic() - started
            for group in groups:
                before_pids = {pid for pid, proc in first.items() if proc[0].split(":")[0] == group}
                after_pids = {pid for pid, proc in last.items() if proc[0].split(":")[0] == group}
                pids = before_pids & after_pids
                stable = bool(pids) and before_pids == after_pids and all(first[pid][2] == last[pid][2] for pid in pids)
                ticks = sum(last[pid][1] - first[pid][1] for pid in pids) if stable else ""
                pss = [
                    re.search(r"TOTAL PSS:\s*(\d+)", shell("dumpsys", "meminfo", "-s", pid))
                    for pid in sorted(after_pids)
                ]
                total_pss = sum(int(match.group(1)) for match in pss) if pss and all(pss) else ""
                writer.writerow([app, trial, group, ticks, round(elapsed, 3), total_pss, stable, "sampled"])
                file.flush()
            for _ in range(7):
                swipe(reverse=True)
            time.sleep(.8)
            if distance(frame(), after) >= 14:
                writer.writerow([app, trial, "", "", "", "", "", "reset_unverified"])
                file.flush()
                break
