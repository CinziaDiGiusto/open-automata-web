#!/bin/sh
# Rebuild src/assets/tree-sitter-erlang.wasm from WhatsApp's grammar.
# The result is committed, so this is only needed to update the grammar.
# Usage: scripts/build-erlang-grammar.sh [TAG]
set -eu

TAG="${1:-0.23.0}"
CLI="tree-sitter-cli@0.27.3"   # keep in step with the web-tree-sitter version in package.json
REPO="https://github.com/WhatsApp/tree-sitter-erlang.git"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/src/assets"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

git clone --quiet --depth 1 --branch "$TAG" "$REPO" "$TMP/grammar"
COMMIT="$(git -C "$TMP/grammar" rev-parse HEAD)"
mkdir -p "$OUT"
(cd "$TMP/grammar" && npx --yes "$CLI" build --wasm -o "$OUT/tree-sitter-erlang.wasm" .)
printf 'tree-sitter-erlang %s (%s), built with %s\n' "$TAG" "$COMMIT" "$CLI" > "$OUT/tree-sitter-erlang.VERSION"
ls -l "$OUT/tree-sitter-erlang.wasm"
cat "$OUT/tree-sitter-erlang.VERSION"
