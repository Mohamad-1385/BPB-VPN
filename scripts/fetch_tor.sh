#!/usr/bin/env bash
# Fetches Tor Project's official Android expert bundles and installs, per ABI:
#   tor      → android/app/src/main/jniLibs/<abi>/libtor.so
#   lyrebird → android/app/src/main/jniLibs/<abi>/liblyrebird.so   (obfs4, meek, webtunnel, snowflake)
# plus, once: Tor's IPv4 and IPv6 GeoIP files (for ExitNodes by country) and pt_config.json
# (the built-in bridges) as app assets. Both binaries are executables despite the .so names:
# Android only installs native libraries, and runs them from nativeLibraryDir.
# Hashes are from https://dist.torproject.org/torbrowser/$VERSION/sha256sums-signed-build.txt
# When no official mirror answers from the runner, the same files are taken from the upstream
# project's last release APK (built by this same script) — prebuilt, so not hash-checked here.
# Failures are reported as workflow annotations: the job logs aren't readable otherwise.
# Paths are relative to this script (scripts/), so it runs from anywhere.
set -euo pipefail
cd "$(dirname "$0")"

VERSION=16.0.3
JNI=../android/app/src/main/jniLibs
ASSETS=../android/app/src/main/assets
FALLBACK_APK="https://github.com/bia-pain-bache/BPB-VPN/releases/download/v1.3.4/bpb-1.3.4-universal.apk"

declare -A ABI=([aarch64]=arm64-v8a [armv7]=armeabi-v7a [x86_64]=x86_64)
declare -A SHA=(
  [aarch64]=9d052898c39e8aeaa2035df4db205ef7f6afadfd26e606ca42107d1f1f08f5a5
  [armv7]=07146c3c874e609591832465979d2347e4b9b80542ef720af99241e5acd74783
  [x86_64]=4a0725397295facb1dca506a89b6c6583a2246300134764850ffd9c1e06e31c1
)

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

official=0
for base in \
  "https://dist.torproject.org/torbrowser/$VERSION" \
  "https://archive.torproject.org/torbrowser/$VERSION"; do
  attempt_ok=1
  for arch in aarch64 armv7 x86_64; do
    file="tor-expert-bundle-android-$arch-$VERSION.tar.gz"
    echo "fetching $file from $base"
    rc=0
    curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors \
      -o "$TMP/$file" "$base/$file" || rc=$?
    if [ $rc -ne 0 ]; then
      echo "::error::download failed for $file from $base (curl exit $rc)"
      attempt_ok=0
      break
    fi
    if ! echo "${SHA[$arch]}  $TMP/$file" | sha256sum -c --quiet -; then
      echo "::error::sha256 mismatch for $file from $base"
      attempt_ok=0
      break
    fi
    mkdir -p "$TMP/$arch" "$JNI/${ABI[$arch]}"
    tar -xzf "$TMP/$file" -C "$TMP/$arch"
    cp "$TMP/$arch/tor/libTor.so" "$JNI/${ABI[$arch]}/libtor.so"
    cp "$TMP/$arch/tor/pluggable_transports/lyrebird" "$JNI/${ABI[$arch]}/liblyrebird.so"
  done
  if [ "$attempt_ok" -eq 1 ]; then
    official=1
    cp "$TMP/aarch64/data/geoip" "$ASSETS/tor_geoip"
    cp "$TMP/aarch64/data/geoip6" "$ASSETS/tor_geoip6"
    cp "$TMP/aarch64/tor/pluggable_transports/pt_config.json" "$ASSETS/pt_config.json"
    break
  fi
done

if [ "$official" -ne 1 ]; then
  echo "::warning::No official Tor mirror answered; extracting Tor, lyrebird and the geo files from the upstream v1.3.4 release APK (prebuilt by this same script)."
  rm -rf "$JNI/arm64-v8a" "$JNI/armeabi-v7a" "$JNI/x86_64"
  mkdir -p "$JNI/arm64-v8a" "$JNI/armeabi-v7a" "$JNI/x86_64"
  rc=0
  curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors \
    -o "$TMP/upstream.apk" "$FALLBACK_APK" || rc=$?
  if [ $rc -ne 0 ]; then
    echo "::error::could not download the fallback APK from $FALLBACK_APK (curl exit $rc)"
    exit 1
  fi
  if ! unzip -o -q "$TMP/upstream.apk" 'lib/*' 'assets/tor_geoip' 'assets/tor_geoip6' \
    'assets/pt_config.json' -d "$TMP/apk"; then
    echo "::error::the fallback APK could not be unpacked"
    exit 1
  fi
  for need in \
    lib/arm64-v8a/libtor.so lib/armeabi-v7a/libtor.so lib/x86_64/libtor.so \
    lib/arm64-v8a/liblyrebird.so lib/armeabi-v7a/liblyrebird.so lib/x86_64/liblyrebird.so \
    assets/tor_geoip assets/tor_geoip6 assets/pt_config.json; do
    if [ ! -f "$TMP/apk/$need" ]; then
      echo "::error::the fallback APK lacks $need"
      exit 1
    fi
  done
  for abi in arm64-v8a armeabi-v7a x86_64; do
    cp "$TMP/apk/lib/$abi/libtor.so" "$JNI/$abi/libtor.so"
    cp "$TMP/apk/lib/$abi/liblyrebird.so" "$JNI/$abi/liblyrebird.so"
  done
  cp "$TMP/apk/assets/tor_geoip" "$ASSETS/tor_geoip"
  cp "$TMP/apk/assets/tor_geoip6" "$ASSETS/tor_geoip6"
  cp "$TMP/apk/assets/pt_config.json" "$ASSETS/pt_config.json"
fi

ls -la "$JNI"/*/libtor.so "$JNI"/*/liblyrebird.so "$ASSETS"/tor_*
