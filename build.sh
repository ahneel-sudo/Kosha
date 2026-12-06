#!/bin/zsh
# Builds Kosha and installs it to ~/Applications/Kosha.app.
# Build products live in ~/Library/Developer/Kosha, outside the repo.
#
# Usage: ./build.sh            release build, install
#        ./build.sh --debug    debug build, install
#        ./build.sh --open     install, then quit the running copy and open the new one
set -euo pipefail
here=${0:A:h}
name="Kosha"
scratch="$HOME/Library/Developer/$name/build"
config=release
[[ " $* " == *" --debug "* ]] && config=debug
version=$(<"$here/VERSION")

# Sign with your Apple Development certificate when you have one (Xcode >
# Settings > Accounts). Otherwise sign ad hoc, which is fine for your own Mac,
# but macOS then asks for folder access again after every rebuild.
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -oE '"(Developer ID Application|Apple Development): [^"]*"' | tr -d '"' || true)
fi
[[ -n "$identity" ]] || identity=-

build_log=$(mktemp)
build_ok=1
swift build -c "$config" --product "$name" --package-path "$here" --scratch-path "$scratch" > "$build_log" 2>&1 || build_ok=0
grep -E "error|warning:|Build complete" "$build_log" | grep -v "^\[" | grep -v "ld: warning" || true
if [[ "$build_ok" != 1 ]]; then
  echo "build failed. Full log: $build_log"
  exit 1
fi
rm -f "$build_log"
bin="$scratch/$config/$name"
[[ -x "$bin" ]] || { echo "build failed: no binary"; exit 1; }
# swift build can report success while an edited file failed to compile. Catch that.
stale=$(find "$here/Sources" -name '*.swift' -newer "$bin" | head -1)
if [[ -n "$stale" ]]; then
  echo "build failed: binary is older than $stale"
  swift build -c $config --product "$name" --package-path "$here" --scratch-path "$scratch" 2>&1 | grep -E "error" | head -20
  exit 1
fi

app="$HOME/Applications/$name.app"
mkdir -p "$HOME/Applications"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/$name"
sed -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" -e "s/__VERSION__/$version/" "$here/Info.plist.in" > "$app/Contents/Info.plist"
cp -X "$here/Resources/AppIcon.icns" "$here/Resources/KoshaMark.png" "$here/Resources/KoshaMark-dark.png" "$app/Contents/Resources/"
xattr -cr "$app"
if [[ "$identity" == "-" ]]; then
  codesign --force --sign - "$app" 2>&1 | grep -v "replacing existing signature" || true
else
  codesign --force --options runtime --timestamp --sign "$identity" "$app" 2>&1 | grep -v "replacing existing signature" || true
fi
echo "installed $app $version (signed: ${identity})"

if [[ " $* " == *" --open "* ]]; then
  osascript -e "quit app \"$name\"" 2>/dev/null || true
  sleep 0.5
  open "$app"
fi
