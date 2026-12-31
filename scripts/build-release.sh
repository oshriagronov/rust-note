#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

require_settings() {
    local name
    for name in "$@"; do
        [[ -n "${!name:-}" ]] || fail "Missing release signing setting $name."
    done
}

platform="${1:?Pass android or ios.}"
output_dir="${2:?Pass an output directory.}"
: "${VERSION:?Set the expected app version.}" "${BUILD_NUMBER:?Set the expected build number.}"

case "$platform" in
    android)
        require_settings ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD \
            ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD ANDROID_CERT_SHA256
        ;;
    ios) ;;
    *) fail "Expected android or ios." ;;
esac

mkdir -p "$output_dir"
output_dir="$(cd -- "$output_dir" && pwd)"
scratch="$(mktemp -d)"
chmod 700 "$scratch"
cleanup() {
    rm -rf -- "$scratch"
}
trap cleanup EXIT

decode() {
    printf '%s' "$1" | openssl base64 -d -A > "$2"
    [[ -s "$2" ]] || fail "Could not decode signing material."
}

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root/app"
[[ ! -e .filled-notebooks || "${FILLED_NOTEBOOKS:-false}" == true ]] ||
    fail "Remove app/.filled-notebooks. Releases never include filled notebooks."

build_android() {
    local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
    [[ -n "$sdk" ]] || fail "Set ANDROID_HOME to the Android SDK directory."
    # Conscrypt loads a native library. Grant access only to the apksigner JVM.
    local -a apksigner=("$sdk/build-tools/36.0.0/apksigner" -J-enable-native-access=ALL-UNNAMED)
    local aapt="$sdk/build-tools/36.0.0/aapt"
    local apk="$scratch/rust-note-v$VERSION.apk"
    local expected_cert actual_cert signatures manifest

    expected_cert="$(printf '%s' "$ANDROID_CERT_SHA256" | tr -d ':' | tr '[:upper:]' '[:lower:]')"
    [[ "$expected_cert" =~ ^[a-f0-9]{64}$ ]] || fail "ANDROID_CERT_SHA256 must be a SHA-256 certificate fingerprint."
    decode "$ANDROID_KEYSTORE_BASE64" "$scratch/release.keystore"
    unset ANDROID_KEYSTORE_BASE64
    # Flutter regenerates the release registrant during its build-time pub step.
    # A standalone pub get includes the debug-only integration_test plugin.
    (
        unset ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_PASSWORD
        flutter pub get --enforce-lockfile
        flutter build apk --release --target-platform android-arm64
        git diff --exit-code -- pubspec.lock
    )
    "${apksigner[@]}" sign --ks "$scratch/release.keystore" --ks-key-alias "$ANDROID_KEY_ALIAS" \
        --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
        --v4-signing-enabled false --out "$apk" build/app/outputs/flutter-apk/app-release.apk
    signatures="$("${apksigner[@]}" verify --print-certs "$apk")"
    actual_cert="$(sed -n 's/^Signer #[0-9][0-9]* certificate SHA-256 digest: //p' <<< "$signatures")"
    [[ "$actual_cert" == "$expected_cert" ]] || fail "APK signer does not match the pinned release certificate."
    manifest="$("$aapt" dump badging "$apk" | sed -n '/^package:/p')"
    [[ "$manifest" == "package: name='org.rustnote.rust_note' versionCode='$BUILD_NUMBER' versionName='$VERSION'"* ]] ||
        fail "APK manifest does not match the tagged app ID, version and build."
    printf 'Verified Android %s+%s, certificate SHA-256 %s\n' "$VERSION" "$BUILD_NUMBER" "$actual_cert"
    mv -- "$apk" "$output_dir/"
}

build_ios() {
    local app_bundle="build/ios/iphoneos/Runner.app"
    local ipa="$scratch/rust-note-v$VERSION.ipa"
    local plist=/usr/libexec/PlistBuddy
    local signature

    flutter pub get --enforce-lockfile
    flutter build ios --release --no-codesign --no-pub
    [[ -d "$app_bundle" ]] || fail "Xcode did not build Runner.app."
    [[ "$("$plist" -c 'Print :CFBundleIdentifier' "$app_bundle/Info.plist")" == org.rustnote.rustNote &&
       "$("$plist" -c 'Print :CFBundleShortVersionString' "$app_bundle/Info.plist")" == "$VERSION" &&
       "$("$plist" -c 'Print :CFBundleVersion' "$app_bundle/Info.plist")" == "$BUILD_NUMBER" ]] ||
        fail "iPad app metadata does not match the tagged app ID, version and build."
    [[ ! -e "$app_bundle/embedded.mobileprovision" ]] ||
        fail "The unsigned release must not embed a provisioning profile."
    # The linker can add an ad hoc signature without using a certificate.
    signature="$(codesign --display --verbose=2 "$app_bundle" 2>&1)" || true
    [[ "$signature" != *$'\n'Authority=* ]] ||
        fail "The unsigned release must not use a signing certificate."

    mkdir "$scratch/Payload"
    ditto "$app_bundle" "$scratch/Payload/Runner.app"
    ditto -c -k --norsrc --keepParent "$scratch/Payload" "$ipa"
    unzip -tq "$ipa"
    mv -- "$ipa" "$output_dir/"
    printf 'Packaged unsigned iPadOS %s+%s at %s/%s\n' "$VERSION" "$BUILD_NUMBER" "$output_dir" "${ipa##*/}"
}

"build_$platform"
