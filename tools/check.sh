#!/bin/zsh
# Runs the engine checks (copying, skipping, mirror safety, OneDrive name
# rules, schedule, storage) in /tmp. Prints PASS/FAIL per check; exit 0 when all pass.
# No test framework needed, so it works with the Command Line Tools alone.
set -euo pipefail
here=${0:A:h:h}
swift run -q --package-path "$here" --scratch-path "$HOME/Library/Developer/Kosha/check-build" KoshaChecks
