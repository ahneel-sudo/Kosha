#!/bin/zsh
# Runs Kosha's self-test: the real engine on folders in /tmp, plus macOS
# checks. Your settings and your OneDrive are not touched. Exit 0 when all pass.
#   tools/selftest.sh             safe: /tmp only
#   tools/selftest.sh --onedrive  also writes and replaces one 1 KB test file in
#                                 your OneDrive (Mac Backup/.kosha-selftest), then removes it
set -u
app=~/Applications/Kosha.app/Contents/MacOS/Kosha
[[ -x $app ]] || { echo "Kosha is not installed yet. Run ./build.sh first."; exit 1; }
home=$(mktemp -d /tmp/kosha-selftest-home.XXXX)
KOSHA_HOME=$home $app --selftest "$@"
code=$?
rm -rf "$home"
exit $code
