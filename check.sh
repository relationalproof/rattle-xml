#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

bazel_bin=${BAZEL:-../rattle/rattle/build/bazel}
if [[ -z ${BAZEL:-} && ! -x "$bazel_bin" ]]; then
    bazel_bin=bazel
fi
"$bazel_bin" test //xml:xml //xml:xml_test //cli:escape_text //xml_check:xml_check "$@"
python3 tests/stream.py
python3 tests/xml_check.py
