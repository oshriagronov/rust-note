#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

tag="${1:?Pass the release tag.}"
commit="${2:?Pass the verified release commit.}"
: "${GITHUB_REPOSITORY:?Set the GitHub repository.}"
packages=("rust-note-$tag.apk" "rust-note-$tag.ipa")

check_remote_tag() {
    local ref="refs/tags/$tag^{}"
    local remote
    remote="$(git ls-remote --exit-code origin "$ref")"
    [[ "$remote" == "$commit"$'\t'"$ref" ]] || fail "The remote release tag no longer matches the build."
}

read_releases() {
    gh api --paginate --slurp "repos/$GITHUB_REPOSITORY/releases?per_page=100" |
        jq -c '[.[][]]'
}

read_release() {
    read_releases |
        jq -c --arg tag "$tag" '
            [ .[] | select(.tag_name == $tag) ] |
            if length > 1 then error("Multiple releases for " + $tag) else first // null end'
}

# Compare numeric version components, not publication dates or tag strings.
# Only the current, digest-verified draft may compete with published stable releases.
newest_release_tag() {
    read_releases |
        jq -er --arg candidate "${1:-}" '
            [ .[] | select(.prerelease == false and
                (.draft == false or .tag_name == $candidate)) |
                select(.tag_name | test("^v[0-9]+[.][0-9]+[.][0-9]+$")) ] |
            max_by(.tag_name | ltrimstr("v") | split(".") | map(tonumber)) |
            .tag_name // error("No stable release found")'
}

verify_latest() {
    local expected actual latest
    # Read again after publication; the API can briefly lag an edit.
    for delay in 0 1 2 4 8 15; do
        sleep "$delay"
        expected="$(newest_release_tag)" || return 1
        latest="$(gh api "repos/$GITHUB_REPOSITORY/releases/latest")" || continue
        actual="$(jq -r .tag_name <<< "$latest")"
        if [[ "$actual" == "$expected" ]] &&
            jq -e --arg tag "$expected" '
                . as $release |
                (["rust-note-" + $tag + ".apk", "rust-note-" + $tag + ".ipa", "sidestore.json"] |
                    all(.[]; . as $name | any($release.assets[];
                        .name == $name and .state == "uploaded" and
                        ((.digest // "") | test("^sha256:[0-9a-f]{64}$")))))
            ' <<< "$latest" >/dev/null; then
            printf 'Verified Latest points to %s with all release assets.\n' "$expected"
            return 0
        fi
    done
    fail "Latest is ${actual:-unavailable}; expected $expected. Inspect the release and its assets before retrying."
}

asset_digest() {
    sha256sum "$1" | awk '{print "sha256:" $1}'
}

check_remote_tag
for asset in "${packages[@]}"; do
    [[ -s "$asset" ]] || fail "Verified build artifact $asset is missing."
done
release_date="$(git show -s --format=%cI "$commit")"
python3 "$(dirname -- "${BASH_SOURCE[0]}")/build-sidestore-source.py" \
    "$GITHUB_REPOSITORY" "$tag" "${packages[1]}" "$release_date" sidestore.json
assets=("${packages[@]}" sidestore.json)

release="$(read_release)"
if [[ "$release" == null ]]; then
    gh release create "$tag" --verify-tag --draft --title "rust-note-$tag" --generate-notes \
        --notes "The Android APK is for ARM64 tablets. The unsigned iPad IPA requires signing and provisioning before installation. See the [installation guide](https://github.com/$GITHUB_REPOSITORY/blob/$commit/CONTRIBUTING.md#release-packages)." \
        --repo "$GITHUB_REPOSITORY"
    # A newly created draft can take a few seconds to appear in the release list.
    for delay in 0 1 2 4 8 15; do
        sleep "$delay"
        release="$(read_release)"
        [[ "$release" == null ]] || break
    done
    [[ "$release" != null ]] || fail "The new draft release could not be found."
fi

uploads=()
for asset in "${assets[@]}"; do
    remote_digest="$(jq -r --arg name "$asset" '
        .assets[] | select(.name == $name) |
        if .state == "uploaded" then .digest // "missing digest" else .state end
    ' <<< "$release")"
    if [[ -z "$remote_digest" ]]; then
        [[ "$(jq -r .draft <<< "$release")" == true ]] ||
            fail "Published release $tag is missing $asset. Inspect the release before retrying."
        uploads+=("$asset")
    elif [[ "$remote_digest" != "$(asset_digest "$asset")" ]]; then
        fail "Release $tag already has a different or incomplete $asset. Inspect it before retrying."
    fi
done

if [[ "${#uploads[@]}" != 0 ]]; then
    gh release upload "$tag" "${uploads[@]}" --repo "$GITHUB_REPOSITORY"
fi
release="$(read_release)"
for asset in "${assets[@]}"; do
    jq -e --arg name "$asset" --arg digest "$(asset_digest "$asset")" '
        any(.assets[]; .name == $name and .state == "uploaded" and .digest == $digest)
    ' <<< "$release" >/dev/null || fail "GitHub did not confirm the upload of $asset."
done

check_remote_tag
[[ "$(jq -r .prerelease <<< "$release")" == false ]] ||
    fail "Release $tag is a prerelease; inspect it before retrying."
newest="$(newest_release_tag "$tag")"
if [[ "$tag" == "$newest" ]]; then
    # This tag is the highest stable version, and all its assets passed verification.
    if [[ "$(jq -r .draft <<< "$release")" == true ]]; then
        gh release edit "$tag" --draft=false --latest --repo "$GITHUB_REPOSITORY"
    else
        # Safe reruns may repair a stale Latest marker without re-uploading assets.
        current_latest="$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" | jq -r .tag_name)" || current_latest=""
        if [[ "$current_latest" != "$tag" ]]; then
            gh release edit "$tag" --latest --repo "$GITHUB_REPOSITORY"
        fi
    fi
elif [[ "$(jq -r .draft <<< "$release")" == true ]]; then
    gh release edit "$tag" --draft=false --latest=false --repo "$GITHUB_REPOSITORY"
else
    printf 'Release %s already contains all verified assets.\n' "$tag"
fi
verify_latest
