#!/bin/bash
# Build only the real view/model sources. No app delegate, install, app bundle or LaunchAgent.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  cat <<'USAGE'
Usage: scripts/preview-pulsar.sh [--output DIR] [--scene NAME[,NAME...]] [--scheme light|dark|both]
                                 [--size 390x620] [--settings-size 568x620] [--card-size 85..135]
Scenes: all (default), antigravity, codex, claude, grok, cursor, kimi, deepseek, token,
        general, menubar, layout, providers, migration.
Extra scenes: quota-options, token-day, token-history, token-models, codex-compact, onboarding,
              claude-stale, grok-login, cursor-spend, token-empty, token-client.
Default: all 14 main screens in both appearances. Prints the PNG paths.
USAGE
  exit 0
fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pulsar-render.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/tmp"
source "$ROOT/scripts/swift-sdk.sh"
# Snapshot sources so concurrent editing cannot change inputs midway through compilation.
mkdir "$WORK/sources"
ln -s "$ROOT/Assets" "$WORK/Assets"
for file in "$ROOT"/Sources/*.swift; do
  [[ "$file" == "$ROOT/Sources/main.swift" ]] || cp "$file" "$WORK/sources/"
done
cp "$ROOT"/scripts/preview-pulsar/*.swift "$WORK/sources/"
xcrun swiftc -j 6 -swift-version 5 -target arm64-apple-macosx13.0 \
  -framework AppKit -framework SwiftUI -framework Security -framework CryptoKit -framework Combine -lsqlite3 \
  "$WORK"/sources/*.swift -o "$WORK/PulsarPreview"
# Migration paths derive URLs from Foundation's home directory.
# Do not inherit any provider-specific environment variable from the shell.
env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$WORK/home" CFFIXED_USER_HOME="$WORK/home" \
  TMPDIR="$WORK/tmp/" LANG=en_US.UTF-8 "$WORK/PulsarPreview" "$WORK/home" "${TMPDIR:-/tmp}" "$@"
