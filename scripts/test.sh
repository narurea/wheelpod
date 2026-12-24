#!/bin/bash
# テストを、ふつうのフォルダと、iPod と同じ FAT32 の仮想ディスクの両方で実行する。
#
# 曲の取り込みは、同梱するツールと、手元だけで動くサーバーを使って1回目に確かめる。
set -euo pipefail
cd "$(dirname "$0")/.."

image=build/fat32.img
volume="$PWD/build/fat32"

# 変数は、TEST_RUNNER_ を頭に付けて渡すと、外した名前でテストに届く
run_tests() {
    xcodebuild test -quiet \
        -project Wheelpod.xcodeproj -scheme Wheelpod \
        -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath build/DerivedData
}

scripts/fetch-tools.sh

echo "ふつうのフォルダでテストします"
TEST_RUNNER_WHEELPOD_TEST_TOOLS="$PWD/build/AppTools/Tools" run_tests

echo "FAT32 の仮想ディスクでテストします"
rm -f "$image"
diskutil image create blank --fs MS-DOS --size 1g --volumeName WHEELPOD "$image"
diskutil image attach --nobrowse --mountPoint "$volume" "$image"
trap 'diskutil eject "$volume"' EXIT
TEST_RUNNER_WHEELPOD_TEST_VOLUME="$volume" run_tests

echo "すべて成功しました"
