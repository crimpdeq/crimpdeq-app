#!/usr/bin/env bash
# Checks that an APK is intact, signed, aligned and installable as the Crimpdeq app.
#
# Usage: scripts/check-apk.sh APK
#   EXPECTED_CERT_SHA256  signer certificate SHA-256 that the APK must have (release builds)
#   EXPECTED_VERSION_NAME versionName that the APK must have (release builds)
# Needs ANDROID_HOME with build-tools, and Java for apksigner.
set -euo pipefail

PACKAGE=com.example.crimpdeq
ABIS=(arm64-v8a armeabi-v7a x86_64)

fail() { echo "error: $*" >&2; exit 1; }

apk=${1:?usage: scripts/check-apk.sh APK}
[[ -f $apk ]] || fail "$apk not found"
[[ -n ${ANDROID_HOME:-} ]] || fail "ANDROID_HOME is not set"
build_tools=$(printf '%s\n' "$ANDROID_HOME"/build-tools/* | sort -V | tail -n 1)
[[ -x $build_tools/apksigner ]] || fail "no build-tools in $ANDROID_HOME"

unzip -tq "$apk" >/dev/null || fail "$apk is not an intact zip"
# -P 16: uncompressed native libraries must be aligned to 16 KB pages.
"$build_tools/zipalign" -c -P 16 4 "$apk" || fail "$apk is not aligned"

certs=$("$build_tools/apksigner" verify --print-certs "$apk") || fail "$apk signature does not verify"
# Lines read "Signer #1 certificate ..." up to build-tools 36, "V2 Signer: certificate ..." after.
cert_sha256=$(sed -n 's/.*certificate SHA-256 digest: //p' <<<"$certs" | sort -u)
[[ $(grep -c . <<<"$cert_sha256") == 1 ]] ||
  fail "expected 1 signer certificate, found: ${cert_sha256:-none}"
grep -m 1 'certificate DN:' <<<"$certs"
echo "Certificate SHA-256: $cert_sha256"
if [[ -n ${EXPECTED_CERT_SHA256:-} ]]; then
  expected=$(tr -d ': ' <<<"$EXPECTED_CERT_SHA256" | tr '[:upper:]' '[:lower:]')
  [[ $cert_sha256 == "$expected" ]] ||
    fail "signer $cert_sha256 is not the release key $expected; installed apps would refuse the update"
fi

badging=$("$build_tools/aapt2" dump badging "$apk") || fail "aapt2 cannot parse $apk"
package_line=$(head -n 1 <<<"$badging")
echo "$package_line"
grep -q "^package: name='$PACKAGE' " <<<"$package_line" || fail "package name is not $PACKAGE"
if [[ -n ${EXPECTED_VERSION_NAME:-} ]]; then
  grep -q " versionName='$EXPECTED_VERSION_NAME' " <<<"$package_line" ||
    fail "versionName is not $EXPECTED_VERSION_NAME"
fi

files=$(unzip -Z1 "$apk")
for abi in "${ABIS[@]}"; do
  for lib in libflutter.so libapp.so; do
    grep -qx "lib/$abi/$lib" <<<"$files" || fail "lib/$abi/$lib is missing"
  done
done

echo "$apk: OK"
