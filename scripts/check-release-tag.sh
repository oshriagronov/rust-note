#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

tag="${1:?Pass the release tag.}"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Expected a tag such as v0.12.1."
ref="refs/tags/$tag"
[[ "$(git cat-file -t "$ref")" == tag ]] || fail "$tag must be an annotated tag."
commit="$(git rev-parse "$ref^{commit}")"
[[ "$commit" == "$(git rev-parse HEAD)" ]] || fail "Check out the release commit."
if [[ -n "${GITHUB_SHA:-}" ]]; then
    [[ "$commit" == "$(git rev-parse "$GITHUB_SHA^{commit}")" ]] ||
        fail "$tag no longer points to the commit that triggered this run."
fi
git rev-list --first-parent origin/main | grep -Fx "$commit" >/dev/null ||
    fail "$tag must point to a commit on the first-parent history of main."

version_line() {
    git show "$1:app/pubspec.yaml" | sed -n '/^version:/p'
}

version_pattern='^version:[[:blank:]]+([0-9]+\.[0-9]+\.[0-9]+)\+([1-9][0-9]*)$'
[[ "$(version_line "$commit")" =~ $version_pattern ]] ||
    fail "app/pubspec.yaml must contain a version and build number."
version="${BASH_REMATCH[1]}"
build="${BASH_REMATCH[2]}"
[[ "$tag" == "v$version" ]] || fail "$tag does not match app version $version."
parent="$commit^1"
[[ "$(version_line "$parent")" =~ $version_pattern ]] ||
    fail "Could not read the previous app version and build number."
[[ "$version" != "${BASH_REMATCH[1]}" && "$build" -gt "${BASH_REMATCH[2]}" ]] ||
    fail "An app release must bump both the version and the build number."

# A version bump alone cannot make a documentation or tooling change an app release.
if git diff --quiet "$parent" "$commit" -- \
    app/android app/ios app/lib app/assets app/hook app/l10n.yaml app/pubspec.lock \
    scripts/build-release.sh \
    rust/Cargo.toml rust/Cargo.lock ':(glob)rust/crates/*/Cargo.toml' \
    ':(glob)rust/crates/*/src/**' ':(exclude,glob)**/*.md' &&
    git diff --quiet -I '^version:' "$parent" "$commit" -- app/pubspec.yaml; then
    fail "$tag has no app changes relative to its first parent."
fi

printf 'commit=%s\nversion=%s\nbuild=%s\n' "$commit" "$version" "$build"
