#!/usr/bin/env bash
# Sign a checked Play bundle with a dedicated PKCS12 upload key.
set -euo pipefail
umask 077
input="${1:?Pass an unsigned AAB}"
output="${2:?Pass a new output AAB path}"
[[ -s "$input" && ! -e "$output" ]] || exit 1
: "${PLAY_UPLOAD_KEYSTORE_BASE64:?}" "${PLAY_UPLOAD_PASSWORD:?}" "${PLAY_UPLOAD_ALIAS:?}" "${PLAY_UPLOAD_SHA256:?}"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
printf '%s' "$PLAY_UPLOAD_KEYSTORE_BASE64" | openssl base64 -d -A > "$scratch/upload.p12"
unset PLAY_UPLOAD_KEYSTORE_BASE64
expected=$(printf '%s' "$PLAY_UPLOAD_SHA256" | tr -d ':' | tr '[:upper:]' '[:lower:]')
[[ "$expected" =~ ^[0-9a-f]{64}$ ]] || exit 1
keyargs=(-keystore "$scratch/upload.p12" -storetype PKCS12 -storepass:env PLAY_UPLOAD_PASSWORD)
keytool -exportcert "${keyargs[@]}" -alias "$PLAY_UPLOAD_ALIAS" -file "$scratch/upload.der"
actual=$(openssl dgst -sha256 -r "$scratch/upload.der" | cut -d' ' -f1)
[[ "$actual" == "$expected" ]] || { echo 'Unexpected Play upload certificate' >&2; exit 1; }
jarsigner "${keyargs[@]}" -signedjar "$scratch/upload.aab" "$input" "$PLAY_UPLOAD_ALIAS"
jarsigner -verify -strict "${keyargs[@]}" "$scratch/upload.aab" "$PLAY_UPLOAD_ALIAS"
mv "$scratch/upload.aab" "$output"
