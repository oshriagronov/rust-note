import csv
import pathlib
import re
import statistics
import subprocess
import sys
import time

apps = {
    "Rust Note": "org.rustnote.rust_note/.MainActivity",
    "Goodnotes": "com.goodnotes.android.app/.twa.GoodnotesLauncherActivity",
    "Notability": "com.gingerlabs.notability/.app.AppIconDefault",
}

def shell(*args):
    return subprocess.check_output(["adb", "shell", *args], text=True, timeout=30)

def field(result, label):
    return re.search(rf"^{label}:\s*(.+)$", result, re.M).group(1).strip()

names = sys.argv[2:] or list(apps)
trials = int(sys.argv[1])
rows = []
out = pathlib.Path(__file__).with_name("launch.csv")
with out.open("w", newline="") as file:
    writer = csv.writer(file)
    writer.writerow(["round", "app", "launch_state", "activity", "total_time_ms", "resumed_activity"])
    for trial in range(trials):
        offset = trial % len(names)
        for app in names[offset:] + names[:offset]:
            shell("input", "keyevent", "KEYCODE_HOME")
            time.sleep(0.4)
            result = shell("am", "start", "-S", "-W", "-n", apps[app])
            if field(result, "Status") != "ok":
                raise RuntimeError(result)
            time.sleep(1.2)
            resumed = re.search(r"topResumedActivity=ActivityRecord\{[^ ]+ u\d+ ([^ ]+)", shell("dumpsys", "activity", "activities"))
            row = [trial + 1, app, field(result, "LaunchState"), field(result, "Activity"),
                   int(field(result, "TotalTime")), resumed.group(1) if resumed else ""]
            writer.writerow(row)
            file.flush()
            rows.append(row)

for name in names:
    times = [row[4] for row in rows if row[1] == name and row[2] == "COLD"]
    if times:
        print(name, len(times), statistics.median(times), min(times), max(times))
