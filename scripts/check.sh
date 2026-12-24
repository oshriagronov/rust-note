#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: scripts/check.sh quick [diff|rust [filter]|flutter [test/file_test.dart]]
       scripts/check.sh premerge <android-serial> <ipad-id> [--backup]
       scripts/check.sh backup <android-serial> <ipad-id>
       scripts/check.sh performance <ink|grid|document|eraser> <android-serial> [ipad-id]
HELP
}

cd "$(dirname "$0")/.."
logs=
required=
unset RN_INK_BENCH RN_GRID_BENCH RN_DOCUMENT_BENCH RN_ERASER_BENCH RN_ANDROID_PROFILE RN204_FIXTURE
if ! command -v flutter >/dev/null && [[ -x "$HOME/develop/flutter/bin/flutter" ]]; then
    export PATH="$HOME/develop/flutter/bin:$PATH"
fi

# Keep each invocation private, including synthetic backup data.
run() {
    local name=$1
    shift
    if [[ -z $logs ]]; then
        logs=$(mktemp -d "${TMPDIR:-/tmp}/rust-note-check.XXXXXX")
        printf 'Logs: %s\n' "$logs"
    fi
    local log="$logs/$name.log"
    local start=$SECONDS
    local status=0
    "$@" >"$log" 2>&1 || status=$?
    if (( status == 0 )) && [[ -n $required ]] && ! grep -Eq "$required" "$log"; then
        printf 'Missing %s\n' "$required" >>"$log"
        status=1
    fi
    if (( status != 0 )); then
        printf 'FAIL %s (exit %s) %s\n' "$name" "$status" "$log" >&2
        exit "$status"
    fi
    printf 'PASS %s (%ss)\n' "$name" "$((SECONDS - start))"
}

app() (
    cd app
    "$@"
)

cargo_workspace() {
    cargo +1.99.1 "$1" --locked --manifest-path rust/Cargo.toml --workspace "${@:2}"
}

rust_checks() {
    run rust-format cargo +1.99.1 fmt --manifest-path rust/Cargo.toml --all -- --check
    run clippy cargo_workspace clippy --all-targets -- -D warnings
}

flutter_checks() {
    run dart-format app dart format --output=none --set-exit-if-changed lib hook test integration_test
    run analyze app flutter analyze
}

ipad() {
    app flutter test integration_test/notebook_test.dart -d "$1" --no-uninstall "${@:2}"
}

fixture_from() {
    awk '/RN204_FIXTURE / { data = $NF } END { if (!data) exit 1; print data }' "$1"
}

backup() {
    local fixture
    local required='RN204_RESTORED transferred'
    fixture=$(fixture_from "$logs/android.log") || { echo 'Missing Android fixture'; return 1; }
    run ipad ipad "$2" "--dart-define=RN204_FIXTURE=$fixture"
    fixture=$(fixture_from "$logs/ipad.log") || { echo 'Missing iPad fixture'; return 1; }
    run android-profile env RN_ANDROID_PROFILE=1 RN204_FIXTURE="$fixture" ./scripts/test-android-device.sh "$1"
}

performance() {
    local flag marker value=true
    case "$1" in
        ink) flag=RN_INK_BENCH; marker=RN243; value=1 ;;
        grid) flag=RN_GRID_BENCH; marker=RN_GRID_BENCH ;;
        document) flag=RN_DOCUMENT_BENCH; marker=RN211_OPEN; value=1 ;;
        eraser) flag=RN_ERASER_BENCH; marker=RN212_ERASE; value=1 ;;
        *) usage; exit 2 ;;
    esac
    local required="$marker "
    run android env RN_ANDROID_PROFILE=1 "$flag=$value" ./scripts/test-android-device.sh "$2"
    if [[ $# == 3 ]]; then
        run ipad ipad "$3" "--dart-define=$flag=true"
    fi
    for file in "$logs"/*.log; do
        grep -F "$marker " "$file" | cut -c1-400 | tail -6
    done
}

case "${1:-}" in
    quick)
        case "$#:${2:-}" in
            1:) rust_checks; flutter_checks ;;
            2:diff) run diff git diff --check HEAD ;;
            2:rust) rust_checks ;;
            2:flutter) flutter_checks ;;
            3:rust) [[ -n "$3" && "$3" != -* ]] || exit 2
                required='test result: ok. [1-9][0-9]* passed' run rust-focused cargo_workspace test "$3" ;;
            3:flutter) [[ "$3" == test/*_test.dart ]] || exit 2
                run flutter-focused app flutter test "$3" ;;
            *) usage; exit 2 ;;
        esac
        ;;
    premerge|backup)
        if [[ $# != 3 && ! ( $# == 4 && $1 == premerge && $4 == --backup ) ]]; then
            usage
            exit 2
        fi
        if [[ $1 == premerge ]]; then
            rust_checks
            flutter_checks
            run rust-tests cargo_workspace test
            run flutter-tests app flutter test test
        fi
        run android ./scripts/test-android-device.sh "$2"
        if [[ $1 == backup || $# == 4 ]]; then
            backup "$2" "$3"
        else
            run ipad ipad "$3"
        fi
        ;;
    performance)
        [[ $# == 3 || $# == 4 ]] || { usage; exit 2; }
        performance "${@:2}"
        ;;
    --help|-h) usage ;;
    *) usage; exit 2 ;;
esac
