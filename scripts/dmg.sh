#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/Chalkolate.app
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
name="Chalkolate-$version"
codesign --verify --strict --all-architectures "$app"
lipo "$app/Contents/MacOS/Chalkolate" -verify_arch arm64 x86_64
tmp=$(mktemp -d "$PWD/build/dmg.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
root="$tmp/Chalkolate"
mkdir "$root"
ditto --noextattr --noqtn --norsrc "$app" "$root/Chalkolate.app"
ln -s /Applications "$root/Applications"
codesign --verify --strict --all-architectures "$root/Chalkolate.app"
# Author HFS+ without attaching a virtual disk. This works on headless build hosts.
hdiutil makehybrid -hfs -hfs-volume-name Chalkolate -hfs-openfolder "$root" -o "$tmp/base.dmg" "$root"
hdiutil convert "$tmp/base.dmg" -format UDZO -o "$tmp/$name.dmg"
hdiutil verify "$tmp/$name.dmg"
(cd "$tmp" && shasum -a 256 "$name.dmg" > "$name.dmg.sha256")
mv "$tmp/$name.dmg" "$tmp/$name.dmg.sha256" dist/
(cd dist && shasum -a 256 -c "$name.dmg.sha256")
