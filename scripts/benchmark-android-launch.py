#!/usr/bin/env python3
"""Record or summarize Android Activity Manager cold-launch timing."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
from statistics import median
import subprocess
import time

APPS = {
    "Rust Note": ("org.rustnote.rust_note/.MainActivity", "org.rustnote.rust_note"),
    "Goodnotes": ("com.goodnotes.android.app/.twa.GoodnotesLauncherActivity", "com.sec.android.app.sbrowser"),
    "Notability": ("com.gingerlabs.notability/.app.AppIconDefault", "com.gingerlabs.notability"),
}


def shell(*args):
    return subprocess.check_output(["adb", "shell", *args], text=True, timeout=45)


def measure(path, rounds, browser):
    apps = dict(APPS)
    apps["Goodnotes"] = (apps["Goodnotes"][0], browser)
    data = {
        "schema": 1, "timestamp_utc": datetime.now(timezone.utc).isoformat(),
        "device": {key: shell("getprop", prop).strip() for key, prop in (
            ("model", "ro.product.model"), ("android", "ro.build.version.release"),
            ("build", "ro.build.version.incremental"))},
        "wifi_enabled": shell("settings", "get", "global", "wifi_on").strip(),
        "apps": {}, "trials": [],
    }
    for name, (component, display_package) in apps.items():
        package = component.split("/")[0]
        packages = dict.fromkeys((package, display_package))
        for pkg in packages:
            version = re.search(r"\bversionName=([^\r\n]+)", shell("dumpsys", "package", pkg))
            if not version:
                raise ValueError(f"Could not find app version for {pkg}.")
            packages[pkg] = version[1].strip()
        data["apps"][name] = {"component": component, "display_package": display_package,
                              "versions": packages}
    with path.open("x") as output:
        try:
            names = list(apps)
            for index in range(rounds):
                offset = index % len(names)
                for name in names[offset:] + names[:offset]:
                    shell("input", "keyevent", "KEYCODE_HOME")
                    time.sleep(.4)
                    launch = shell("am", "start", "-S", "-W", "-n", apps[name][0])
                    time.sleep(1.2)
                    resumed = sorted(set(re.findall(r"topResumedActivity=ActivityRecord\{\S+ u\d+ (\S+)",
                                                   shell("dumpsys", "activity", "activities"))))
                    data["trials"].append({"round": index + 1, "app": name,
                                           "activity_manager_output": launch, "resumed": resumed})
                print(f"Round {index + 1}/{rounds}", flush=True)
        finally:
            json.dump(data, output, indent=2)
            output.write("\n")
    return data


def summarize(data):
    for name, config in data["apps"].items():
        prefix = config["display_package"] + "/"
        rows = [row for row in data["trials"] if row["app"] == name]
        accepted = []
        excluded = []
        for row in rows:
            fields = dict(re.findall(r"^(Status|LaunchState|Activity|TotalTime):\s*(\S+)",
                                     row["activity_manager_output"], re.M))
            total = fields.get("TotalTime", "")
            if (fields.get("Status") == "ok" and fields.get("LaunchState") == "COLD"
                    and fields.get("Activity", "").startswith(prefix)
                    and len(row["resumed"]) == 1 and row["resumed"][0].startswith(prefix)
                    and total.isdecimal() and int(total) > 0):
                accepted.append(int(total))
            else:
                excluded.append(str(row["round"]))
        print(f"{name}: {len(accepted)}/{len(rows)} accepted", end="")
        if accepted:
            print(f", median {median(accepted):g} ms, range {min(accepted)}–{max(accepted)} ms", end="")
        if excluded:
            print(f", excluded rounds {', '.join(excluded)}", end="")
        print()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--output", type=Path)
    mode.add_argument("--summarize", type=Path)
    parser.add_argument("--rounds", type=int, default=20)
    parser.add_argument("--goodnotes-browser", default=APPS["Goodnotes"][1])
    args = parser.parse_args()
    if args.rounds < 1 or not re.fullmatch(r"[\w.]+", args.goodnotes_browser):
        parser.error("Provide a positive round count and a valid browser package.")
    try:
        data = (json.loads(args.summarize.read_text()) if args.summarize
                else measure(args.output, args.rounds, args.goodnotes_browser))
        summarize(data)
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(str(error)) from error
