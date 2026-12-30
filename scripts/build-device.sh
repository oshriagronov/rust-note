#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: scripts/build-device.sh [all|android|ios] [--filled]

  all       Build the Android APK, then the iPadOS IPA (default).
  android   Build an APK for ARM64 Android tablets. Use release signing when available.
  ios       Build a signed release IPA for provisioned iPads. Without macOS,
            download the unsigned IPA that GitHub built for the pushed branch.
  --filled  Add a 256-page notebook with 200,704 strokes and an undo test
            notebook on first launch, for stress testing. Never for releases.

Packages are written to dist/device-tests/ in the repository.
See CONTRIBUTING.md for signing and device setup.
USAGE
}

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

filled=false
if [[ $# -gt 0 && "${!#}" == --filled ]]; then
    filled=true
    set -- "${@:1:$#-1}"
fi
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

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export FILLED_NOTEBOOKS="$filled"
suffix=""
[[ "$filled" == false ]] || suffix=-filled
marker="$repo_root/app/.filled-notebooks"
if [[ "$target" == ios && "$(uname -s)" != Darwin ]]; then
    exec "$repo_root/scripts/download-ios-build.sh"
fi

if ! command -v flutter >/dev/null 2>&1; then
    [[ -x "$HOME/develop/flutter/bin/flutter" ]] ||
        fail "Flutter was not found. Add its bin directory to PATH."
    export PATH="$HOME/develop/flutter/bin:$PATH"
fi

output_dir="$repo_root/dist/device-tests"
mkdir -p "$output_dir"
staging_dir="$(mktemp -d "$output_dir/.build.XXXXXX")"
trap 'rm -rf -- "$staging_dir" "$marker"' EXIT
rm -f -- "$marker"
[[ "$filled" == false ]] || touch "$marker"

build_android() (
    local apk="rust-note$suffix-android-arm64.apk"
    local version_line version build package keychain_password
    local keystore="$HOME/RustNoteSigning/rust-note-release.p12"
    local android_studio_java="/Applications/Android Studio.app/Contents/jbr/Contents/Home"

    if [[ "$(uname -s)" == Darwin ]]; then
        if [[ -z "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}" && -d "$HOME/Library/Android/sdk" ]]; then
            export ANDROID_HOME="$HOME/Library/Android/sdk"
        fi
        if [[ -z "${JAVA_HOME:-}" && -x "$android_studio_java/bin/java" ]]; then
            export JAVA_HOME="$android_studio_java"
        fi
        if [[ -z "${ANDROID_KEYSTORE_BASE64:-}" && -s "$keystore" ]] &&
            keychain_password="$(security find-generic-password -a "$(id -un)" \
                -s 'Rust Note Android release keystore' -w 2>/dev/null)" &&
            [[ -n "$keychain_password" ]]; then
            ANDROID_KEYSTORE_BASE64="$(openssl base64 -A -in "$keystore")"
            export ANDROID_KEYSTORE_BASE64
            export ANDROID_KEY_ALIAS=rust-note-release
            export ANDROID_KEYSTORE_PASSWORD="$keychain_password" ANDROID_KEY_PASSWORD="$keychain_password"
            export ANDROID_CERT_SHA256=708222a1ad5f9df7066ef5ab98fcc4251327b6d8198ee4a856155413962a86b8
        fi
    fi

    if [[ -n "${ANDROID_KEYSTORE_BASE64:-}" ]]; then
        version_line="$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml)"
        [[ "$version_line" =~ ^([0-9]+\.[0-9]+\.[0-9]+)\+([1-9][0-9]*)$ ]] ||
            fail "Expected an app version and build number in app/pubspec.yaml."
        version="${BASH_REMATCH[1]}"
        build="${BASH_REMATCH[2]}"
        VERSION="$version" BUILD_NUMBER="$build" "$repo_root/scripts/build-release.sh" android "$staging_dir"
        package="$staging_dir/rust-note-v$version.apk"
    else
        printf 'Release signing key unavailable. Building a profile APK with the local debug key.\n'
        unset ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_PASSWORD
        flutter pub get --enforce-lockfile
        flutter build apk --profile --target-platform android-arm64 --no-pub
        package="$staging_dir/$apk"
        cp build/app/outputs/flutter-apk/app-profile.apk "$package"
    fi
    unset ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_PASSWORD keychain_password
    unzip -tq "$package"
    mv -f "$package" "$output_dir/$apk"
    printf 'Created %s\n' "$output_dir/$apk"
)

build_ios() {
    local app_bundle="build/ios/iphoneos/Runner.app"
    local ipa="rust-note$suffix-ipados.ipa"

    if [[ "$(uname -s)" != Darwin ]]; then
        "$repo_root/scripts/download-ios-build.sh"
        return
    fi
    if ! xcodebuild -version >/dev/null 2>&1; then
        fail "The local iPadOS build requires Xcode."
    fi

    flutter pub get --enforce-lockfile
    if ! flutter build ios --release --no-pub; then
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

if [[ "$target" != ios ]]; then
    build_android
fi
if [[ "$target" != android ]]; then
    build_ios
fi
