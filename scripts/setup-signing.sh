#!/bin/bash
# 公開用の署名に使う証明書と鍵を作り、この Mac のキーチェーンに入れる。最初に1回だけ実行する。
#
# なくすと更新を配れなくなるので、バックアップも書き出す。
# バックアップは中身を誰でも使える形なので、終わったら USB メモリなどの安全な場所へ移すこと。
#
# 別の Mac に戻すとき（generate_keys は下の $sparkle にある）:
#   security import certificate.p12 -k ~/Library/Keychains/login.keychain-db -P wheelpod -T /usr/bin/codesign
#   generate_keys --account wheelpod -f sparkle-private-key.txt
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

identity="Wheelpod Self-Signed"
account=wheelpod
backup="$HOME/Wheelpod-signing-backup"
sparkle=build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin

if security find-certificate -c "$identity" >/dev/null 2>&1; then
    echo "証明書 $identity はもうキーチェーンにあります。何も変更していません。" >&2
    exit 1
fi

xcodebuild -resolvePackageDependencies -quiet \
    -project Wheelpod.xcodeproj -scheme Wheelpod -derivedDataPath build/DerivedData

mkdir "$backup"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat >"$work/certificate.conf" <<EOF
[req]
prompt = no
distinguished_name = name
x509_extensions = extensions
[name]
CN = $identity
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
# キーチェーンが読める形式で書き出せるように、macOS 付属の openssl を使う
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 \
    -config "$work/certificate.conf" -keyout "$work/key.pem" -out "$work/certificate.pem"
/usr/bin/openssl pkcs12 -export -name "$identity" -passout pass:wheelpod \
    -inkey "$work/key.pem" -in "$work/certificate.pem" -out "$backup/certificate.p12"
security import "$backup/certificate.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P wheelpod -T /usr/bin/codesign

"$sparkle/generate_keys" --account "$account"
"$sparkle/generate_keys" --account "$account" -x "$backup/sparkle-private-key.txt"
public_key="$("$sparkle/generate_keys" --account "$account" -p)"
plutil -replace SUPublicEDKey -string "$public_key" Config/Info.plist

echo "SUPublicEDKey は Config/Info.plist に書き込みました。"
echo "バックアップ: $backup"
