#!/usr/bin/env bash
# Builds Halyard's Go programs with fixed, path- and time-independent
# settings and writes SHA256SUMS. Two builds of the same commit with the
# same Go toolchain (pinned by go.mod) must give identical files: CI builds
# on two different runner images and compares them with each other and
# with the Windows release build (see .github/workflows/halyard.yml).
#
#   tests/reproducible-build.sh OUTDIR
#   env: VERSION (default 0.0.0), CONTROL, PINNED (as in the release build)
#
# Not covered: the Electron app and the NSIS installer (electron-builder
# output is not byte-for-byte reproducible), and wireguard.dll (a signed
# third-party binary checked by hash instead).
set -euo pipefail
out=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")/.."
export CGO_ENABLED=0 GOFLAGS=-buildvcs=false GOAMD64=v1 SOURCE_DATE_EPOCH=0
v=${VERSION:-0.0.0}
ld="-s -w -buildid= -X main.version=$v"
go version > "$out/TOOLCHAIN"
for cmd in halyardd halyard halyard-control halyard-node halyard-root; do
  GOOS=linux GOARCH=amd64 go build -trimpath -ldflags "$ld" -o "$out/linux-amd64/$cmd" ./cmd/$cmd
done
# The Windows service and CLI exactly as the release step builds them.
GOOS=windows GOARCH=amd64 go build -trimpath -ldflags "$ld -X main.defaultControlURL=${CONTROL:-} -X main.defaultPinnedKeys=${PINNED:-}" -o "$out/windows-amd64/halyardd.exe" ./cmd/halyardd
GOOS=windows GOARCH=amd64 go build -trimpath -ldflags "$ld" -o "$out/windows-amd64/halyard.exe" ./cmd/halyard
(cd "$out" && find linux-amd64 windows-amd64 -type f | sort | xargs sha256sum > SHA256SUMS)
cat "$out/SHA256SUMS"
