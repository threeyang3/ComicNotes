#!/usr/bin/env bash
set -euo pipefail
epub_script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
epub_test_dir="$(mktemp -d "${TMPDIR:-/tmp}/manjian-epub-dom.XXXXXX")"
trap 'rm -rf -- "$epub_test_dir"' EXIT
cp "$epub_script_dir/dom/package.json" "$epub_script_dir/dom/package-lock.json" "$epub_test_dir/"
npm ci --include=dev --ignore-scripts --no-audit --no-fund --prefix "$epub_test_dir" --cache "$epub_test_dir/npm-cache"
EPUB_DOM_MODULES="$epub_test_dir/node_modules" node "$epub_script_dir/epub_interactions_test.cjs"
