#!/usr/bin/env bash
# Called by build-device.sh on machines that cannot run Xcode.
# Waits for the pushed branch's iPad test build, replaces the local IPA with it
# and deletes the copy on GitHub.
set -euo pipefail

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

workflow=.github/workflows/ios-test-build.yml
artifact=ios-test-build
ipa=rust-note-ipados.ipa
target_ipa="$ipa"

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
command -v gh >/dev/null 2>&1 || fail "Install the GitHub CLI (gh) to download iPad test builds."
gh auth status >/dev/null 2>&1 || fail "Sign in to GitHub with: gh auth login"

branch="$(git symbolic-ref --quiet --short HEAD)" || fail "Check out a branch first."
[[ "$branch" != main ]] || fail "iPad test builds run on branches other than main."
[[ -f "$workflow" ]] || fail "This branch has no iPad test build workflow. Merge the latest main into it."
git diff --quiet HEAD -- || fail "Commit and push your changes first. GitHub builds the pushed commit."
head="$(git rev-parse HEAD)"
remote="$(git ls-remote origin "refs/heads/$branch" | cut -f1)"
[[ "$remote" == "$head" ]] || fail "Local $branch and origin/$branch differ. Push or pull first."

# Start the build from a temporary branch with one extra commit that turns the
# notebooks on. The local branch, index and files stay as they are.
if [[ "${FILLED_NOTEBOOKS:-false}" == true ]]; then
    branch="filled/$branch"
    target_ipa=rust-note-filled-ipados.ipa
    index="$(mktemp -u)"
    head="$(
        export GIT_INDEX_FILE="$index"
        git read-tree "$head"
        git update-index --add --cacheinfo \
            "100644,$(git hash-object -w --stdin </dev/null),app/.filled-notebooks"
        git commit-tree "$(git write-tree)" -p "$head" -m "Temporary build with filled notebooks"
    )"
    rm -f -- "$index"
    git push --quiet --force origin "$head:refs/heads/$branch"
    trap 'git push --quiet origin --delete "$branch"' EXIT
fi

# Pushes that only change documentation do not start a build, so accept an
# earlier commit when everything else is identical.
find_run() {
    local id sha
    while read -r id sha; do
        # A temporary build is only ever its own commit.
        if [[ "$branch" == filled/* ]]; then
            [[ "$sha" == "$head" ]] || continue
            printf '%s\n' "$id"
            return
        fi
        if git cat-file -e "$sha^{commit}" 2>/dev/null &&
            git diff --quiet "$sha" "$head" -- . ':(exclude,glob)**/*.md' ':(exclude)docs'; then
            printf '%s\n' "$id"
            return
        fi
    done < <(gh api --method GET "repos/{owner}/{repo}/actions/runs" \
        -f branch="$branch" -f event=push -F per_page=100 \
        --jq ".workflow_runs[] | select(.path == \"$workflow\") | \"\(.id) \(.head_sha)\"")
}

run=""
for _ in {1..12}; do
    run="$(find_run)"
    [[ -z "$run" ]] || break
    sleep 5
done
[[ -n "$run" ]] || fail "GitHub has no iPad test build for $branch. Push a change outside the documentation to start one."

run_state() {
    gh api "repos/{owner}/{repo}/actions/runs/$run" \
        --jq '"\(.run_attempt) \(.status) \(.conclusion) \(.html_url)"'
}
artifact_id() {
    gh api "repos/{owner}/{repo}/actions/runs/$run/artifacts" \
        --jq "[.artifacts[] | select(.name == \"$artifact\" and (.expired | not))][0].id // empty"
}

read -r attempt status conclusion url <<< "$(run_state)"
minimum_attempt="$attempt"
# An earlier download or the one-day limit may have removed the build already.
if [[ "$status" == completed ]] &&
    { [[ "$conclusion" == cancelled ]] || { [[ "$conclusion" == success ]] && [[ -z "$(artifact_id)" ]]; }; }; then
    printf 'The previous build is no longer on GitHub. Building it again.\n'
    gh run rerun "$run"
    minimum_attempt=$((attempt + 1))
fi

printf 'Waiting for the iPad build of %s: %s\n' "$branch" "$url"
for _ in {1..360}; do
    # Tolerate a brief network failure while waiting.
    if state="$(run_state)"; then
        read -r attempt status conclusion url <<< "$state"
        if [[ "$attempt" -ge "$minimum_attempt" && "$status" == completed ]]; then
            break
        fi
    fi
    status=waiting
    sleep 10
done
[[ "$status" == completed ]] || fail "The iPad build did not finish within an hour. See $url"
[[ "$conclusion" == success ]] || fail "The iPad build ended with: $conclusion. See $url
If GitHub had no Mac available, retry with: gh run rerun $run"

id="$(artifact_id)"
[[ -n "$id" ]] || fail "The build finished without an IPA. See $url"
output_dir="$PWD/dist/device-tests"
mkdir -p "$output_dir"
staging_dir="$(mktemp -d "$output_dir/.build.XXXXXX")"
cleanup() {
    rm -rf -- "$staging_dir"
    [[ "$branch" != filled/* ]] || git push --quiet origin --delete "$branch"
}
trap cleanup EXIT
gh run download "$run" --name "$artifact" --dir "$staging_dir"
unzip -tq "$staging_dir/$ipa"
mv -f "$staging_dir/$ipa" "$output_dir/$target_ipa"
printf 'Created %s\n' "$output_dir/$target_ipa"

if gh api --method DELETE "repos/{owner}/{repo}/actions/artifacts/$id" >/dev/null; then
    printf 'Deleted the copy on GitHub.\n'
else
    printf 'Warning: Could not delete the copy on GitHub. It expires within a day.\n' >&2
fi
printf 'The IPA is unsigned. Sign and install it with Sideloadly or SideStore.\n'
