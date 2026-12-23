#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ -z ${RAILS_RUBY:-} ]] && command -v mise >/dev/null && root=$(mise where ruby@3.4.13 2>/dev/null); then
    RAILS_RUBY="$root/bin/ruby"
fi
exec "${RAILS_RUBY:-ruby}" tests/rails/check.rb "$@"
