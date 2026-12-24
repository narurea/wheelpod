#!/bin/bash
# アプリを、開いてドラッグするだけで入れられるディスクイメージ（dmg）にする。
#
#   scripts/make-dmg.sh <Wheelpod.app> <できる.dmg>
set -euo pipefail

app="$1"
dmg="$2"
docs="$(cd "$(dirname "$0")/../docs" && pwd)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# mktemp のフォルダは自分しか開けないので、ほかの人の Mac でも開けるようにしておく
chmod 755 "$work"
ditto "$app" "$work/Wheelpod.app"
ln -s /Applications "$work/Applications"
cp "$docs/install.txt" "$work/はじめに読んでください.txt"

rm -f "$dmg"
hdiutil create -quiet -volname Wheelpod -srcfolder "$work" -fs HFS+ -format ULMO "$dmg"
hdiutil verify -quiet "$dmg"
