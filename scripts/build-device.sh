#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: scripts/build-device.sh [all|android|ios]

  all       Build the Android APK, then the signed iPadOS IPA (default).
  android   Build a profile APK for ARM64 Android tablets.
  ios       Build a signed release IPA for provisioned iPads.

Packages are written to dist/device-tests/ in the repository.
See CONTRIBUTING.md for Xcode signing and device setup.
USAGE
}

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

target="${1:-all}"
if [[ $# -gt 1 ]]; then
    usage >&2
    exit 2
fi
case "$target" in
    all|android|ios) ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

if [[ "$target" == ios && "$(uname -s)" != Darwin ]]; then
    fail "The iPadOS build requires macOS and Xcode."
fi

if command -v flutter >/dev/null 2>&1; then
    flutter_bin=flutter
elif [[ -x "$HOME/develop/flutter/bin/flutter" ]]; then
    flutter_bin="$HOME/develop/flutter/bin/flutter"
else
    fail "Flutter was not found. Add its bin directory to PATH."
fi

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
output_dir="$repo_root/dist/device-tests"
mkdir -p "$output_dir"
staging_dir="$(mktemp -d "$output_dir/.build.XXXXXX")"
trap 'rm -rf -- "$staging_dir"' EXIT

build_android() {
    local apk="rust-note-android-arm64.apk"
    "$flutter_bin" build apk --profile --target-platform android-arm64 --no-pub
    cp build/app/outputs/flutter-apk/app-profile.apk "$staging_dir/$apk"
    unzip -tq "$staging_dir/$apk"
    mv -f "$staging_dir/$apk" "$output_dir/$apk"
    printf 'Created %s\n' "$output_dir/$apk"
}

build_ios() {
    local app_bundle="build/ios/iphoneos/Runner.app"
    local ipa="rust-note-ipados.ipa"

    if [[ "$(uname -s)" != Darwin ]] || ! xcodebuild -version >/dev/null 2>&1; then
        fail "The iPadOS build requires macOS and Xcode."
    fi

    if ! "$flutter_bin" build ios --release --no-pub; then
        fail "The iPadOS build failed. For signing and provisioning setup, see CONTRIBUTING.md."
    fi

    # Package the Xcode-signed app as-is so a Personal Team can be used.
    [[ -s "$app_bundle/embedded.mobileprovision" ]] ||
        fail "Xcode did not embed a provisioning profile in Runner.app."
    security cms -D -i "$app_bundle/embedded.mobileprovision" -o "$staging_dir/profile.plist"
    /usr/libexec/PlistBuddy -c 'Print :ProvisionedDevices:0' "$staging_dir/profile.plist" >/dev/null 2>&1 ||
        fail "The embedded provisioning profile must list at least one test device."

    mkdir "$staging_dir/Payload"
    ditto "$app_bundle" "$staging_dir/Payload/Runner.app"
    codesign --verify --deep --strict "$staging_dir/Payload/Runner.app"
    ditto -c -k --norsrc --keepParent "$staging_dir/Payload" "$staging_dir/$ipa"
    unzip -tq "$staging_dir/$ipa"
    mv -f "$staging_dir/$ipa" "$output_dir/$ipa"
    printf 'Created %s\n' "$output_dir/$ipa"
}

cd "$repo_root/app"
"$flutter_bin" pub get --enforce-lockfile

if [[ "$target" != ios ]]; then
    build_android
fi
if [[ "$target" != android ]]; then
    build_ios
fi
