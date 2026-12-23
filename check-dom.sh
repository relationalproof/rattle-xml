#!/usr/bin/env bash
# Optional native integration. The standalone core needs no RattleRuby tree.
set -euo pipefail
cd "$(dirname "$0")"
./build-rattleruby.py
exec "${RUBY:-ruby}" tests/dom/check.rb
