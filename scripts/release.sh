#!/bin/bash
# 新しい版をビルドして署名し、更新情報と一緒に GitHub Releases に公開する。
#
# 先に Config/Version.xcconfig の番号を上げ、変更点を docs/releases/<番号>.md に書いて、
# コミットとプッシュを済ませておく。
#
#   scripts/release.sh             公開する
#   scripts/release.sh --dry-run   公開の直前で止める
set -euo pipefail
cd "$(dirname "$0")/.."

repo=narurea/wheelpod
identity="Wheelpod Self-Signed"
account=wheelpod
archive=build/Wheelpod.xcarchive
app="$archive/Products/Applications/Wheelpod.app"
updates=build/updates
dmg=build/Wheelpod.dmg
sparkle=build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin

fail() {
    echo "エラー: $*" >&2
    exit 1
}

sign() {
    codesign --force --sign "$identity" "$@"
}

version="$(sed -n 's/^MARKETING_VERSION = //p' Config/Version.xcconfig)"
notes="docs/releases/$version.md"
downloads="https://github.com/$repo/releases/download/v$version/"

[[ -f "$notes" ]] || fail "変更点を書いた $notes がない"
if [[ "${1:-}" != --dry-run ]]; then
    [[ -z "$(git status --porcelain)" ]] || fail "コミットしていない変更がある"
    command -v gh >/dev/null || fail "gh が入っていない"
    if gh release view "v$version" --repo "$repo" >/dev/null 2>&1; then
        fail "$version は公開済み。Config/Version.xcconfig の番号を上げる"
    fi
fi

scripts/fetch-tools.sh

rm -rf "$archive"
xcodebuild archive -quiet \
    -project Wheelpod.xcodeproj -scheme Wheelpod \
    -destination 'generic/platform=macOS' \
    -derivedDataPath build/DerivedData \
    -archivePath "$archive" \
    CODE_SIGNING_ALLOWED=NO

# 公開するファイルに、ユーザー名の入ったパスを残さない
leaks="$(grep -rlF "$HOME" "$app" || true)"
[[ -z "$leaks" ]] || fail "ホームフォルダのパスが残っている: $leaks"

[[ "$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist")" == "$("$sparkle/generate_keys" --account "$account" -p)" ]] ||
    fail "Info.plist の SUPublicEDKey が、キーチェーンの鍵と合っていない"

# 内側から順に署名する
framework="$app/Contents/Frameworks/Sparkle.framework"
sign "$framework/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$framework/Versions/B/XPCServices/Downloader.xpc"
sign "$framework/Versions/B/Autoupdate"
sign "$framework/Versions/B/Updater.app"
sign "$framework"
sign "$app"
codesign --verify --deep --strict "$app"

# 前の版の zip は、差分アップデートを作るために残しておく
mkdir -p "$updates"
rm -f "$updates/appcast.xml" "$updates/Wheelpod$version"-*.delta
ditto -c -k --sequesterRsrc --keepParent "$app" "$updates/Wheelpod-$version.zip"
cp "$notes" "$updates/Wheelpod-$version.md"

# URL の先頭は全部の版に同じものが付くので、最新の版だけを載せる
"$sparkle/generate_appcast" \
    --account "$account" \
    --maximum-versions 1 \
    --embed-release-notes \
    --link "https://github.com/$repo" \
    --download-url-prefix "$downloads" \
    "$updates"

files=("$updates/appcast.xml")
while IFS= read -r url; do
    files+=("$updates/${url##*/}")
done < <(grep -oE "${downloads}[^\"]+" "$updates/appcast.xml")

# はじめて入れる人のための dmg。名前に番号を入れないので、最新版への同じリンクがずっと使える
scripts/make-dmg.sh "$app" "$dmg"
files+=("$dmg")
ls -lh "${files[@]}"

if [[ "${1:-}" == --dry-run ]]; then
    echo "公開せずに終了しました。"
    exit
fi

gh release create "v$version" "${files[@]}" \
    --repo "$repo" \
    --target "$(git rev-parse HEAD)" \
    --title "Wheelpod $version" \
    --notes-file "$notes"
