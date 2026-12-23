#!/usr/bin/env bash
set -euo pipefail

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    printf 'Usage: scripts/test-android-device.sh <adb-serial>\n'
    exit 0
fi
if [[ $# -ne 1 ]]; then
    printf 'Usage: scripts/test-android-device.sh <adb-serial>\nRun adb devices -l to find the serial.\n' >&2
    exit 2
fi

serial="$1"
if [[ "$(adb -s "$serial" get-state 2>/dev/null)" != device ]]; then
    printf 'ADB cannot access %s. Connect and authorize the device first.\n' "$serial" >&2
    exit 1
fi

if command -v flutter >/dev/null 2>&1; then
    flutter_bin="$(command -v flutter)"
elif [[ -x "$HOME/develop/flutter/bin/flutter" ]]; then
    flutter_bin="$HOME/develop/flutter/bin/flutter"
else
    printf 'Flutter was not found. Add its bin directory to PATH.\n' >&2
    exit 1
fi

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
test_checkout="$(mktemp -d "${TMPDIR:-/tmp}/rust-note-device-test.XXXXXX")"
trap 'rm -rf -- "$test_checkout"' EXIT

# Flutter can uninstall its test package. Build a different package from a
# temporary checkout so the real app and its existing notebooks are isolated.
rsync -a \
    --exclude=build --exclude=target --exclude=.dart_tool --exclude=.gradle \
    --exclude=.flutter-plugins-dependencies --exclude=local.properties \
    --exclude=ios --exclude=.idea \
    "$repo_root/app" "$repo_root/rust" "$test_checkout/"

gradle_file="$test_checkout/app/android/app/build.gradle.kts"
manifest="$test_checkout/app/android/app/src/main/AndroidManifest.xml"
test_id="org.rustnote.rust_note.device_test"
# Flutter reads the namespace before the APK exists. Both identifiers must be
# isolated, and the qualified activity name still points to the original code.
sed -E "s/(namespace|applicationId) = \"org\.rustnote\.rust_note\"/\1 = \"$test_id\"/" \
    "$gradle_file" > "$test_checkout/isolated.gradle.kts"
if ! grep -Fq "applicationId = \"$test_id\"" "$test_checkout/isolated.gradle.kts" ||
    ! grep -Fq "namespace = \"$test_id\"" "$test_checkout/isolated.gradle.kts"; then
    printf 'Could not set the isolated Android test package ID and namespace.\n' >&2
    exit 1
fi
mv "$test_checkout/isolated.gradle.kts" "$gradle_file"
sed -e 's/android:name="\.MainActivity"/android:name="org.rustnote.rust_note.MainActivity"/' \
    -e 's/android:label="Rust Note"/android:label="Rust Note Device Tests"/' \
    "$manifest" > "$test_checkout/isolated-manifest.xml"
mv "$test_checkout/isolated-manifest.xml" "$manifest"

cd "$test_checkout/app"
"$flutter_bin" pub get --enforce-lockfile
fixture="--dart-define=RN204_FIXTURE=${RN204_FIXTURE:-}"
if [[ ${RN_DOCUMENT_BENCH:-0} == 1 ]]; then
    fixture="--dart-define=RN_DOCUMENT_BENCH=true"
fi
if [[ ${RN_ERASER_BENCH:-0} == 1 ]]; then
    fixture="--dart-define=RN_ERASER_BENCH=true"
fi
if [[ ${RN_GRID_BENCH:-false} == true ]]; then
    fixture="--dart-define=RN_GRID_BENCH=true"
fi
if [[ ${RN_INK_BENCH:-0} == 1 ]]; then
    fixture="--dart-define=RN_INK_BENCH=true"
fi
if [[ ${RN_ANDROID_PROFILE:-0} == 1 ]]; then
    "$flutter_bin" drive --profile --no-pub -d "$serial" "$fixture" \
        --driver=test_driver/integration_test.dart --target=integration_test/notebook_test.dart
else
    "$flutter_bin" test integration_test/notebook_test.dart --no-pub --no-uninstall -d "$serial" "$fixture"
fi
