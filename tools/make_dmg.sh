#!/bin/zsh
# Packs ~/Applications/Kosha.app into dist/Kosha-<version>.dmg with an
# Applications shortcut, ready to share. Run ./build.sh first.
#   tools/make_dmg.sh && open dist
set -euo pipefail
here=${0:A:h:h}
name=Kosha
version=$(<"$here/VERSION")
app="$HOME/Applications/$name.app"
[[ -d "$app" ]] || { echo "build first: ./build.sh"; exit 1; }
mkdir -p "$here/dist"
stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
dmg="$here/dist/$name-$version.dmg"
rm -f "$dmg"
hdiutil create -volname "$name $version" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
rm -rf "$stage"
# Give the DMG file Kosha's icon in Finder.
if command -v sips >/dev/null && command -v DeRez >/dev/null; then
  tmp=$(mktemp -d)
  cp "$here/Resources/AppIcon.icns" "$tmp/icon.icns"
  sips -i "$tmp/icon.icns" >/dev/null 2>&1 || true
  DeRez -only icns "$tmp/icon.icns" > "$tmp/icon.rsrc" 2>/dev/null && Rez -append "$tmp/icon.rsrc" -o "$dmg" && SetFile -a C "$dmg" 2>/dev/null || true
  rm -rf "$tmp"
fi
echo "made $dmg"
echo "Friends opening it the first time: right-click Kosha.app > Open (it is not notarized)."
