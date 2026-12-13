#!/bin/bash
# Synthetic PDFKit/Core Graphics checks. No app launch or external packages.
set -euo pipefail
cd "$(dirname "$0")/.."
workspace=$(mktemp -d "${TMPDIR:-/tmp}/manjian-pdf-tests.XXXXXXXX")
trap 'rm -rf "$workspace"' EXIT
native=packages/comicnotes_editorial_native/darwin/Classes
swiftc -swift-version 5 "$native"/{EditorialFileError,PDFMetadata,PDFOutlinePlan,PDFCopyWriter,PDFIncrementalOutline}.swift \
  tools/native_editorial_test_support/PDFWriterTests.swift -o "$workspace/tests"
"$workspace/tests" "$workspace"
