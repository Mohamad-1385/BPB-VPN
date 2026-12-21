#!/usr/bin/env bash
# Fetches Tor Project's official Android expert bundles and installs, per ABI:
#   tor      → android/app/src/main/jniLibs/<abi>/libtor.so
#   lyrebird → android/app/src/main/jniLibs/<abi>/liblyrebird.so   (obfs4, meek, webtunnel, snowflake)
# plus, once: Tor's IPv4 and IPv6 GeoIP files (for ExitNodes by country) and pt_config.json
# (the built-in bridges) as app assets. Both binaries are executables despite the .so names:
# Android only installs native libraries, and runs them from nativeLibraryDir.
#
# The Tor Browser version is discovered from dist.torproject.org's directory listing (pinned
# versions disappear from dist after a few releases), and every file is checked against that
# version's sha256sums-signed-build.txt. When no official mirror answers from the runner, the
# same files are taken from the upstream project's last release APK (built by this same
# script) — prebuilt, so not hash-checked here.
# Failures are reported as workflow annotations: the job logs aren't readable otherwise.
# Paths are relative to this script (scripts/), so it runs from anywhere.
set -euo pipefail
cd "$(dirname "$0")"

JNI=../android/app/src/main/jniLibs
ASSETS=../android/app/src/main/assets
FALLBACK_APK="https://github.com/bia-pain-bache/BPB-VPN/releases/download/v1.3.4/bpb-1.3.4-universal.apk"

declare -A ABI=([aarch64]=arm64-v8a [armv7]=armeabi-v7a [x86_64]=x86_64)

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

err() { echo "::error::$*"; }
note() { echo "::warning::$*"; }

# --- 1. The versions dist.torproject.org still serves, newest first.
versions=""
listing=$(curl -fsSL --retry 3 --retry-delay 2 -o "$TMP/listing.html" \
  https://dist.torproject.org/torbrowser/ && cat "$TMP/listing.html" || true)
if [ -n "$listing" ]; then
  versions=$(grep -oE '>[0-9]+\.[0-9]+\.[0-9]+/<' "$TMP/listing.html" \
    | tr -d '></' | tr -d '/' | sort -V -r | head -8 || true)
fi
if [ -z "$versions" ]; then
  # The listing itself didn't answer: try a handful of recent versions directly.
  versions="16.0.6 16.0.5 16.0.4 16.0.3 15.0.7 15.0.6"
fi
echo "trying Tor versions: $(echo $versions | tr '\n' ' ')"

# --- 2. First version whose three bundles download and hash-check.
installed=0
for version in $versions; do
  base="https://dist.torproject.org/torbrowser/$version"
  if ! curl -fsSL --retry 2 --retry-delay 2 -o "$TMP/sha.txt" \
    "$base/sha256sums-signed-build.txt"; then
    echo "no sha256sums for $version"
    continue
  fi
  version_ok=1
  for arch in aarch64 armv7 x86_64; do
    file="tor-expert-bundle-android-$arch-$version.tar.gz"
    want=$(awk -v f="$file" '$2 == f || $2 == "*" f {print $1}' "$TMP/sha.txt" | head -1)
    if [ -z "$want" ]; then
      echo "$file not listed for $version"
      version_ok=0
      break
    fi
    echo "fetching $file"
    rc=0
    curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors \
      -o "$TMP/$file" "$base/$file" || rc=$?
    if [ $rc -ne 0 ]; then
      err "download failed for $file (curl exit $rc)"
      version_ok=0
      break
    fi
    if ! echo "$want  $TMP/$file" | sha256sum -c --quiet -; then
      err "sha256 mismatch for $file from $base"
      version_ok=0
      break
    fi
    mkdir -p "$TMP/$arch" "$JNI/${ABI[$arch]}"
    tar -xzf "$TMP/$file" -C "$TMP/$arch"
    cp "$TMP/$arch/tor/libTor.so" "$JNI/${ABI[$arch]}/libtor.so"
    cp "$TMP/$arch/tor/pluggable_transports/lyrebird" "$JNI/${ABI[$arch]}/liblyrebird.so"
  done
  if [ "$version_ok" -eq 1 ]; then
    cp "$TMP/aarch64/data/geoip" "$ASSETS/tor_geoip"
    cp "$TMP/aarch64/data/geoip6" "$ASSETS/tor_geoip6"
    cp "$TMP/aarch64/tor/pluggable_transports/pt_config.json" "$ASSETS/pt_config.json"
    installed=1
    echo "installed the official bundles from $version"
    break
  fi
  # A partial attempt must not shadow the next version's files.
  rm -rf "$JNI/arm64-v8a" "$JNI/armeabi-v7a" "$JNI/x86_64"
done

# --- 3. Fallback: the same files inside the upstream project's last release APK.
if [ "$installed" -ne 1 ]; then
  note "No official Tor mirror answered; extracting Tor, lyrebird and the geo files from the upstream v1.3.4 release APK (prebuilt by this same script)."
  rc=0
  curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors \
    -o "$TMP/upstream.apk" "$FALLBACK_APK" || rc=$?
  if [ $rc -ne 0 ]; then
    err "could not download the fallback APK (curl exit $rc)"
    exit 1
  fi
  err "fallback APK is $(wc -c < "$TMP/upstream.apk") bytes; unpacking"
  # unzip exits 11 when a pattern matches nothing; the per-file check below is the truth.
  unzip -o -q "$TMP/upstream.apk" 'lib/*' 'assets/tor_geoip' 'assets/tor_geoip6' \
    'assets/pt_config.json' -d "$TMP/apk" || true
  mkdir -p "$JNI/arm64-v8a" "$JNI/armeabi-v7a" "$JNI/x86_64"
  for abi in arm64-v8a armeabi-v7a x86_64; do
    for so in libtor liblyrebird; do
      if [ ! -f "$TMP/apk/lib/$abi/$so.so" ]; then
        err "the fallback APK lacks lib/$abi/$so.so"
        exit 1
      fi
      cp "$TMP/apk/lib/$abi/$so.so" "$JNI/$abi/$so.so"
    done
  done
  for asset in tor_geoip tor_geoip6 pt_config.json; do
    if [ ! -f "$TMP/apk/assets/$asset" ]; then
      err "the fallback APK lacks assets/$asset"
      exit 1
    fi
    cp "$TMP/apk/assets/$asset" "$ASSETS/$asset"
  done
  installed=1
fi

ls -la "$JNI"/*/libtor.so "$JNI"/*/liblyrebird.so "$ASSETS"/tor_*
