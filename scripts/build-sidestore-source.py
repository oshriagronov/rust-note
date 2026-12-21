#!/usr/bin/env python3
"""Build the SideStore source from the exact IPA attached to a release."""

import argparse
from datetime import datetime
import hashlib
import json
from pathlib import Path
import plistlib
import re
import zipfile


def make_source(repository: str, tag: str, ipa: Path, release_date: str) -> dict:
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository):
        raise ValueError("Expected a GitHub repository in owner/name format.")
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag) or ipa.name != f"rust-note-{tag}.ipa":
        raise ValueError("Expected a versioned Rust Note release IPA.")
    date = datetime.fromisoformat(release_date.replace("Z", "+00:00"))
    if date.tzinfo is None:
        raise ValueError("The release date must include a time zone.")

    bundle = "Payload/Runner.app"
    with zipfile.ZipFile(ipa) as archive:
        if f"{bundle}/embedded.mobileprovision" in archive.namelist():
            raise ValueError("Expected an IPA without a provisioning profile.")
        info = plistlib.loads(archive.read(f"{bundle}/Info.plist"))

    bundle_id = info["CFBundleIdentifier"]
    version = info["CFBundleShortVersionString"]
    build = info["CFBundleVersion"]
    minimum_os = info["MinimumOSVersion"]
    if bundle_id != "org.rustnote.rustNote" or version != tag[1:] or 2 not in info["UIDeviceFamily"]:
        raise ValueError("IPA bundle, version, or device family does not match Rust Note's iPad release.")
    if not re.fullmatch(r"[1-9][0-9]*", build) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,2}", minimum_os):
        raise ValueError("IPA build number or minimum iPadOS version is invalid.")

    with ipa.open("rb") as binary:
        digest = hashlib.file_digest(binary, "sha256").hexdigest()
    homepage = f"https://github.com/{repository}"
    icon = (
        f"https://raw.githubusercontent.com/{repository}/{tag}/app/ios/Runner/"
        "Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png"
    )
    return {
        "name": "Rust Note",
        "identifier": "org.rustnote.source",
        "sourceURL": f"{homepage}/releases/latest/download/sidestore.json",
        "websiteURL": homepage,
        "iconURL": icon,
        "apps": [{
            "name": info["CFBundleDisplayName"],
            "bundleIdentifier": bundle_id,
            "developerName": "Rust Note contributors",
            "localizedDescription": "An open-source handwriting notebook for iPad. Write and sketch with Apple Pencil, organize notebooks, and annotate PDFs. Your notes stay on your device and work offline.",
            "iconURL": icon,
            "versions": [{
                "version": version,
                "buildVersion": build,
                "date": date.isoformat(),
                "downloadURL": f"{homepage}/releases/download/{tag}/{ipa.name}",
                "size": ipa.stat().st_size,
                "minOSVersion": minimum_os,
                "sha256": digest,
            }],
            "appPermissions": {
                "entitlements": [],
                "privacy": {
                    key: value for key, value in sorted(info.items())
                    if key.startswith("NS") and key.endswith("UsageDescription")
                },
            },
        }],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repository")
    parser.add_argument("tag")
    parser.add_argument("ipa", type=Path)
    parser.add_argument("release_date")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        source = make_source(args.repository, args.tag, args.ipa, args.release_date)
        args.output.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    except (OSError, KeyError, TypeError, ValueError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        parser.exit(1, f"Error building SideStore source: {error}\n")


if __name__ == "__main__":
    main()
