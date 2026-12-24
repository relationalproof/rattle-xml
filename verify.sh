#!/usr/bin/env bash
# Full checks for the public XML library and filter. The optional Rails probe
# needs a separate RattleRuby checkout and has its own strict mode.
set -euo pipefail
cd "$(dirname "$0")"
./check.sh --nocache_test_results
cmp bazel-bin/cli/escape_text.verdict bazel-bin/cli/escape_text
cmp bazel-bin/xml_check/xml_check.verdict bazel-bin/xml_check/xml_check
echo "PASS tested executables match the Rattle verdicts"
"${RUBY:-ruby}" tests/nokogiri.rb
"${RUBY:-ruby}" tests/tags.rb
python3 tests/mutations.py
