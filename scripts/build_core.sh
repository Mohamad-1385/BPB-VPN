#!/usr/bin/env bash
# Builds the app's core (core/: Xray-core, tools, scanners... and a small Android API around it) with gomobile
# into android/app/libs/core.aar, for every Android ABI. Needs the Android SDK and NDK; Go is
# the version in core/go.mod, and gomobile the one pinned there too.
set -euo pipefail
cd "$(dirname "$0")/../core"

export GOFLAGS=-mod=mod
# Build the exact commit: drop the requirement and let go get compute the correct
# pseudo-version for this revision (a stale hand-written one would block the graph).
go mod edit -droprequire=github.com/xtls/xray-core
go get github.com/xtls/xray-core@8822721443495f2e03a5eb468924d522b87d6b7d
# A new graph means new transitive sums; complete them before the readonly build.
go mod tidy
export GOFLAGS=

export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?Set ANDROID_HOME to the Android SDK}}"
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$(ls -d "$ANDROID_HOME"/ndk/* | sort -V | tail -1)}"
OUT=../android/app/libs/core.aar

# gomobile and gobind at go.mod's version, in a local bin directory; gomobile also runs javac
# (JAVA_HOME's, when set).
export GOBIN="$PWD/.bin"
export PATH="$GOBIN${JAVA_HOME:+:$JAVA_HOME/bin}:$PATH"
go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind
gomobile init

mkdir -p "$(dirname "$OUT")"
# -checklinkname=0: a dependency (wlynxg/anet) links into net internals, as in Psiphon's build.
gomobile bind -target=android -androidapi 24 -trimpath -ldflags "-s -w -buildid= -checklinkname=0" -o "$OUT" ./xray
rm -f "${OUT%.aar}-sources.jar"
go version
ls -la "$OUT"
