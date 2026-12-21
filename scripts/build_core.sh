#!/usr/bin/env bash
# Builds the app's core (core/: Xray-core, tools, scanners... and a small Android API around it) with gomobile
# into android/app/libs/core.aar, for every Android ABI. Needs the Android SDK and NDK; Go is
# the version in core/go.mod, and gomobile the one pinned there too.
set -euo pipefail
cd "$(dirname "$0")/../core"

# Any death under `set -e` is annotated directly (workflow commands are parsed from the
# step output, so this does not depend on the log tail).
trap 'echo "::error::build_core.sh died at line ${LINENO} (rc=$?)"' ERR
echo "build_core: start"

export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?Set ANDROID_HOME to the Android SDK}}"
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$(ls -d "$ANDROID_HOME"/ndk/* | sort -V | tail -1)}"

# sing-box (TUIC / AnyTLS helper of the Xray runner): pinned, then tidy so go.sum is complete.
echo "build_core: pinning sing-box"
go get github.com/sagernet/sing-box@v1.14.10 || { echo "::error::build_core: go get failed rc=$?"; exit 1; }
echo "build_core: go mod tidy"
go mod tidy || { echo "::error::build_core: go mod tidy failed rc=$?"; exit 1; }
echo "build_core: installing gomobile"
OUT=../android/app/libs/core.aar

# gomobile and gobind at go.mod's version, in a local bin directory; gomobile also runs javac
# (JAVA_HOME's, when set).
export GOBIN="$PWD/.bin"
export PATH="$GOBIN${JAVA_HOME:+:$JAVA_HOME/bin}:$PATH"
go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind
gomobile init

echo "build_core: gomobile bind"
mkdir -p "$(dirname "$OUT")"
# -checklinkname=0: a dependency (wlynxg/anet) links into net internals, as in Psiphon's build.
gomobile bind -target=android -androidapi 24 -trimpath -ldflags "-s -w -buildid= -checklinkname=0" -o "$OUT" ./xray
rm -f "${OUT%.aar}-sources.jar"
go version
ls -la "$OUT"
