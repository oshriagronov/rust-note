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
    ios)
        require_settings IOS_CERTIFICATE_BASE64 IOS_CERTIFICATE_PASSWORD IOS_PROFILE_BASE64
        ;;
    *) fail "Expected android or ios." ;;
esac

mkdir -p "$output_dir"
output_dir="$(cd -- "$output_dir" && pwd)"
scratch="$(mktemp -d)"
chmod 700 "$scratch"
release_config=""
profile_path=""
keychain=""
original_keychains=()
cleanup() {
    [[ -z "$release_config" ]] || rm -f -- "$release_config"
    [[ -z "$profile_path" ]] || rm -f -- "$profile_path"
    if [[ "${#original_keychains[@]}" != 0 ]]; then
        security list-keychains -d user -s "${original_keychains[@]}" || true
    fi
    [[ -z "$keychain" ]] || security delete-keychain "$keychain" >/dev/null 2>&1 || true
    rm -rf -- "$scratch"
}
trap cleanup EXIT

decode() {
    printf '%s' "$1" | openssl base64 -d -A > "$2"
    [[ -s "$2" ]] || fail "Could not decode signing material."
}

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root/app"

build_android() {
    local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
    [[ -n "$sdk" ]] || fail "Set ANDROID_HOME to the Android SDK directory."
    local apksigner="$sdk/build-tools/36.0.0/apksigner"
    local aapt="$sdk/build-tools/36.0.0/aapt"
    local apk="$scratch/rust-note-android-arm64.apk"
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
    "$apksigner" sign --ks "$scratch/release.keystore" --ks-key-alias "$ANDROID_KEY_ALIAS" \
        --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
        --v4-signing-enabled false --out "$apk" build/app/outputs/flutter-apk/app-release.apk
    signatures="$("$apksigner" verify --print-certs "$apk")"
    actual_cert="$(sed -n 's/^Signer #[0-9][0-9]* certificate SHA-256 digest: //p' <<< "$signatures")"
    [[ "$actual_cert" == "$expected_cert" ]] || fail "APK signer does not match the pinned release certificate."
    manifest="$("$aapt" dump badging "$apk" | sed -n '/^package:/p')"
    [[ "$manifest" == "package: name='org.rustnote.rust_note' versionCode='$BUILD_NUMBER' versionName='$VERSION'"* ]] ||
        fail "APK manifest does not match the tagged app ID, version and build."
    printf 'Verified Android %s+%s, certificate SHA-256 %s\n' "$VERSION" "$BUILD_NUMBER" "$actual_cert"
    mv -- "$apk" "$output_dir/"
}

build_ios() {
    local bundle_id="org.rustnote.rustNote"
    local keychain_password profile_uuid profile_dir ipa app_bundle keychain_list line
    local plist=/usr/libexec/PlistBuddy

    decode "$IOS_CERTIFICATE_BASE64" "$scratch/distribution.p12"
    decode "$IOS_PROFILE_BASE64" "$scratch/release.mobileprovision"
    unset IOS_CERTIFICATE_BASE64 IOS_PROFILE_BASE64
    security cms -D -i "$scratch/release.mobileprovision" -o "$scratch/profile.plist"

    [[ ! -e ios/Flutter/ReleaseSigning.xcconfig ]] || fail "A local ReleaseSigning.xcconfig already exists."
    release_config="$PWD/ios/Flutter/ReleaseSigning.xcconfig"
    profile_uuid="$(python3 - "$scratch" "$bundle_id" "$release_config" <<'PY'
import datetime
import pathlib
import plistlib
import re
import sys

scratch, bundle_id, config = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
profile = plistlib.loads((scratch / "profile.plist").read_bytes())
team, = profile["TeamIdentifier"]
uuid = profile["UUID"]
entitlements = profile["Entitlements"]
if (
    not re.fullmatch(r"[A-Z0-9]{10}", team)
    or not re.fullmatch(r"[0-9a-fA-F-]{36}", uuid)
    or entitlements.get("application-identifier") != f"{team}.{bundle_id}"
    or entitlements.get("get-task-allow") is not False
    or not profile.get("ProvisionedDevices")
    or profile["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
):
    sys.exit("The release requires a current ad hoc profile for " + bundle_id + " with registered devices.")

config.write_text(
    "CODE_SIGN_STYLE[sdk=iphoneos*] = Manual\n"
    "CODE_SIGN_IDENTITY[sdk=iphoneos*] = Apple Distribution\n"
    f"DEVELOPMENT_TEAM[sdk=iphoneos*] = {team}\n"
    f"PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*] = {uuid}\n"
)
(scratch / "export.plist").write_bytes(plistlib.dumps({
    "method": "release-testing",
    "teamID": team,
    "signingStyle": "manual",
    "signingCertificate": "Apple Distribution",
    "provisioningProfiles": {bundle_id: uuid},
    "manageAppVersionAndBuildNumber": False,
}))
print(uuid)
PY
)"
    profile_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
    mkdir -p "$profile_dir"
    [[ ! -e "$profile_dir/$profile_uuid.mobileprovision" ]] ||
        fail "The release profile is already installed in this runner account."
    profile_path="$profile_dir/$profile_uuid.mobileprovision"
    cp "$scratch/release.mobileprovision" "$profile_path"

    keychain="$scratch/release.keychain-db"
    keychain_password="$(openssl rand -hex 32)"
    security create-keychain -p "$keychain_password" "$keychain"
    security set-keychain-settings -lut 3600 "$keychain"
    security unlock-keychain -p "$keychain_password" "$keychain"
    security import "$scratch/distribution.p12" -P "$IOS_CERTIFICATE_PASSWORD" -k "$keychain" -T /usr/bin/codesign
    unset IOS_CERTIFICATE_PASSWORD
    rm -f -- "$scratch/distribution.p12"
    security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
    keychain_list="$(security list-keychains -d user)"
    while IFS='"' read -r _ line _; do
        [[ -z "$line" ]] || original_keychains+=("$line")
    done <<< "$keychain_list"
    security list-keychains -d user -s "$keychain" ${original_keychains[@]+"${original_keychains[@]}"}
    security find-identity -v -p codesigning "$keychain" | grep -F 'Apple Distribution:' >/dev/null ||
        fail "No valid Apple Distribution identity with a private key was imported."

    flutter pub get --enforce-lockfile
    rm -rf -- build/ios/ipa
    flutter build ipa --release --no-pub --export-options-plist="$scratch/export.plist"
    local ipas=(build/ios/ipa/*.ipa)
    [[ "${#ipas[@]}" == 1 && -s "${ipas[0]}" ]] || fail "Xcode did not export one IPA."
    ipa="${ipas[0]}"
    unzip -tq "$ipa"
    ditto -x -k "$ipa" "$scratch/extracted"
    app_bundle="$scratch/extracted/Payload/Runner.app"
    codesign --verify --deep --strict "$app_bundle"
    security cms -D -i "$app_bundle/embedded.mobileprovision" -o "$scratch/embedded.plist"
    [[ "$("$plist" -c 'Print :UUID' "$scratch/embedded.plist")" == "$profile_uuid" ]] ||
        fail "The exported IPA contains the wrong provisioning profile."
    [[ "$("$plist" -c 'Print :CFBundleIdentifier' "$app_bundle/Info.plist")" == "$bundle_id" &&
       "$("$plist" -c 'Print :CFBundleShortVersionString' "$app_bundle/Info.plist")" == "$VERSION" &&
       "$("$plist" -c 'Print :CFBundleVersion' "$app_bundle/Info.plist")" == "$BUILD_NUMBER" ]] ||
        fail "IPA metadata does not match the tagged app ID, version and build."
    printf 'Verified iPadOS %s+%s and ad hoc signature\n' "$VERSION" "$BUILD_NUMBER"
    mv -- "$ipa" "$output_dir/rust-note-ipados.ipa"
}

"build_$platform"
