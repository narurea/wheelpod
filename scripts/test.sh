#!/bin/bash
# テストを、ふつうのフォルダと、iPod と同じ FAT32 の仮想ディスクの両方で実行する。
set -euo pipefail
cd "$(dirname "$0")/.."

image=build/fat32.img
volume="$PWD/build/fat32"

run_tests() {
    xcodebuild test -quiet \
        -project Wheelpod.xcodeproj -scheme Wheelpod \
        -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath build/DerivedData
}

echo "ふつうのフォルダでテストします"
run_tests

echo "FAT32 の仮想ディスクでテストします"
rm -f "$image"
diskutil image create blank --fs MS-DOS --size 1g --volumeName WHEELPOD "$image"
diskutil image attach --nobrowse --mountPoint "$volume" "$image"
trap 'diskutil eject "$volume"' EXIT
# テストには、TEST_RUNNER_ を外した名前で渡る
TEST_RUNNER_WHEELPOD_TEST_VOLUME="$volume" run_tests

echo "すべて成功しました"
