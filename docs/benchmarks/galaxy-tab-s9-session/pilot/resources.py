import csv
import pathlib
import re
import time

from launch_common import apps, field, shell

browser = "com.sec.android.app.sbrowser"
dest = pathlib.Path(__file__).with_name("idle_resources.csv")

def snapshot(packages):
    processes = {}
    for line in shell("ps", "-A", "-o", "PID,NAME").splitlines()[1:]:
        pid, name = line.split(maxsplit=1)
        if any(name == pkg or name.startswith(pkg + ":") for pkg in packages):
            processes[pid] = name
    if not processes:
        raise RuntimeError("No matching application processes")
    result = {}
    for line in shell("cat", *(f"/proc/{pid}/stat" for pid in processes)).splitlines():
        match = re.match(r"^(\d+) \(.*\) (.+)$", line)
        if match:
            pid, stat = match.groups()
            values = stat.split()
            result[pid] = (processes[pid], int(values[11]) + int(values[12]), int(values[19]))
    return result

if __name__ == "__main__":
    with dest.open("w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["round", "app", "process_group", "pss_kib", "cpu_ticks", "interval_seconds", "process_changes", "foreground_activity"])
        for run in range(3):
            names = list(apps)
            names = names[run:] + names[:run]
            for name in names:
                component = apps[name]
                pkg = component.split("/")[0]
                shell("input", "keyevent", "KEYCODE_HOME")
                result = shell("am", "start", "-S", "-W", "-n", component)
                if field(result, "Status") != "ok":
                    raise RuntimeError(result)
                time.sleep(8)
                foreground = re.search(r"topResumedActivity=ActivityRecord\{[^ ]+ u\d+ ([^ ]+)", shell("dumpsys", "activity", "activities"))
                foreground = foreground.group(1) if foreground else ""
                participants = (pkg, browser) if name == "Goodnotes" else (pkg,)
                first = snapshot(participants)
                started = time.monotonic()
                time.sleep(5)
                last = snapshot(participants)
                elapsed = time.monotonic() - started
                for participant in participants:
                    pids = {p for p, value in last.items() if value[0].split(":")[0] == participant}
                    old_pids = {p for p, value in first.items() if value[0].split(":")[0] == participant}
                    shared = pids & old_pids
                    stable = all(last[p][2] == first[p][2] and last[p][1] >= first[p][1] for p in shared)
                    ticks = sum(last[p][1] - first[p][1] for p in shared) if stable and pids == old_pids else ""
                    all_pss = []
                    for pid in sorted(pids):
                        memory = shell("dumpsys", "meminfo", "-s", pid)
                        match = re.search(r"TOTAL PSS:\s*(\d+)", memory)
                        if match:
                            all_pss.append(int(match.group(1)))
                    pss = sum(all_pss) if pids and len(all_pss) == len(pids) else ""
                    writer.writerow([run + 1, name, participant, pss, ticks, round(elapsed, 3), pids != old_pids or not stable, foreground])
                    file.flush()
