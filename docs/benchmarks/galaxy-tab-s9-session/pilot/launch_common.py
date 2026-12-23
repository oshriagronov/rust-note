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
