"""Check the unsigned Play preview from the app directory."""
import struct
from xml.etree import ElementTree
from zipfile import ZipFile


def require(condition, message):
    if not condition:
        raise SystemExit(message)


merged = ElementTree.parse(
    "build/app/intermediates/merged_manifest/release/processReleaseMainManifest/AndroidManifest.xml"
)
require(merged.getroot().get("package") == "org.rustnote.rust_note", "Unexpected app ID")
target = merged.find("uses-sdk").get("{http://schemas.android.com/apk/res/android}targetSdkVersion")
require(int(target) >= 36, f"Unexpected target API {target}")

with ZipFile("build/app/outputs/bundle/release/app-release.aab") as bundle:
    # The bundle manifest is protobuf. Permission names are literal UTF-8 fields.
    manifest = bundle.read("base/manifest/AndroidManifest.xml")
    for permission in (b"REQUEST_INSTALL_PACKAGES", b"INTERNET"):
        require(b"android.permission." + permission not in manifest, permission.decode())
    for path in bundle.namelist():
        if path.startswith("base/dex/"):
            require(b"org.rustnote/updates" not in bundle.read(path), "Installer channel present")
        require(not path.startswith("META-INF/") or not path.endswith(".SF"), "Signed preview")
    libraries = [path for path in bundle.namelist() if path.startswith("base/lib/")]
    for name in ("libapp.so", "libflutter.so", "librust_lib_rust_note.so"):
        require(f"base/lib/arm64-v8a/{name}" in libraries, f"Missing {name}")
    for path in libraries:
        require(path.startswith("base/lib/arm64-v8a/"), path)
        data = bundle.read(path)
        require(data[:6] == b"\x7fELF\x02\x01", f"Expected little-endian ELF64 in {path}")
        # ELF64 program header table. Each PT_LOAD must allow 16 KB pages.
        offset = struct.unpack_from("<Q", data, 32)[0]
        size, count = struct.unpack_from("<HH", data, 54)
        for index in range(count):
            header = offset + index * size
            if struct.unpack_from("<I", data, header)[0] == 1:
                alignment = struct.unpack_from("<Q", data, header + 48)[0]
                require(alignment >= 16384, f"Insufficient LOAD alignment in {path}")
    print(f"Play permissions and {len(libraries)} ARM64 libraries checked")
