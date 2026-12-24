#!/bin/bash
# アプリに同梱するツール（yt-dlp、Deno、ffmpeg）を build/AppTools/Tools に用意する。
#
# yt-dlp と Deno は公式の配布物を取得し、ffmpeg は必要な部品だけをソースからビルドする。
# 用意が済んでいれば何もしない。版を上げるときは、下の番号とハッシュを書き換える。
set -euo pipefail
cd "$(dirname "$0")/.."

ytdlp=2026.12.12
ytdlp_sha256=29148ce37b511c90c7df1972b0c42746b20eef22dfc307224a1364ca3b5e1991
deno=2.9.10
deno_sha256=ca251cc3a3e5372d6e3e45fe897f618b85b810996d23397d5c07c2581e7d0b85
ffmpeg=9.1
ffmpeg_commit=74e4393595cf2b5857f0da925c4e0dd74ea306e5
lame=3.100
lame_sha256=ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e

result=build/AppTools
work="$PWD/$result.work"
tools="$work/result/Tools"
log="$work/build.log"

# 用意が済むと、このスクリプトの写しが残る
if cmp -s scripts/fetch-tools.sh "$result/fetch-tools.sh"; then
    exit
fi

fail() {
    echo "エラー: $*" >&2
    exit 1
}

download() {
    local url="$1" sha256="$2" file="$3"
    curl --fail --location --silent --show-error --output "$file" "$url"
    shasum -a 256 -c - >/dev/null <<<"$sha256  $file" || fail "$url の中身が、記録したハッシュと合わない"
}

# 長い出力は記録に回し、失敗したときだけ終わりの部分を見せる
quietly() {
    "$@" >>"$log" 2>&1 || {
        tail -n 30 "$log" >&2
        fail "失敗したコマンド: $1"
    }
}

rm -rf "$work"
mkdir -p "$tools/Licenses"

echo "yt-dlp $ytdlp を取得しています"
download "https://github.com/yt-dlp/yt-dlp/releases/download/$ytdlp/yt-dlp_macos.zip" "$ytdlp_sha256" "$work/yt-dlp.zip"
ditto -x -k "$work/yt-dlp.zip" "$work/yt-dlp"
# Intel Mac 用のコードは使わないので取り除く
ditto --arch arm64 "$work/yt-dlp" "$tools/yt-dlp/$ytdlp"
(
    # 配布用の zip では、フレームワークの中のリンクが、同じ中身の別のファイルになっている。リンクに戻して小さくする
    cd "$tools/yt-dlp/$ytdlp/_internal"
    rm -rf Python Python.framework/{Python,Resources,Versions/Current}
    ln -s "$(ls Python.framework/Versions)" Python.framework/Versions/Current
    ln -s Versions/Current/Python Versions/Current/Resources Python.framework/
    ln -s Python.framework/Versions/Current/Python Python
)

echo "Deno $deno を取得しています"
download "https://github.com/denoland/deno/releases/download/v$deno/deno-aarch64-apple-darwin.zip" "$deno_sha256" "$work/deno.zip"
ditto -x -k "$work/deno.zip" "$tools"

echo "ffmpeg $ffmpeg をビルドしています（1〜2分かかります）"
MACOSX_DEPLOYMENT_TARGET="$(sed -n 's/.*MACOSX_DEPLOYMENT_TARGET = \(.*\);/\1/p' Wheelpod.xcodeproj/project.pbxproj | head -n 1)"
export MACOSX_DEPLOYMENT_TARGET
jobs="$(sysctl -n hw.ncpu)"
download "https://downloads.sourceforge.net/project/lame/lame/$lame/lame-$lame.tar.gz" "$lame_sha256" "$work/lame.tar.gz"
tar -xzf "$work/lame.tar.gz" -C "$work"
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "n$ffmpeg" https://github.com/FFmpeg/FFmpeg "$work/ffmpeg"
[[ "$(git -C "$work/ffmpeg" rev-parse HEAD)" == "$ffmpeg_commit" ]] || fail "ffmpeg の n$ffmpeg が、記録したコミットと違う"
(
    cd "$work/lame-$lame"
    quietly ./configure --prefix="$work/lame" --disable-shared --disable-frontend --disable-decoder
    quietly make -j"$jobs"
    quietly make install

    cd "$work/ffmpeg"
    # ここに書いたことは、できあがったファイルにも残る。ユーザー名を残さないように、絶対パスは使わない
    quietly ./configure \
        --extra-cflags=-I../lame/include \
        --extra-ldflags=-L../lame/lib \
        --disable-autodetect \
        --disable-avdevice \
        --disable-debug \
        --disable-doc \
        --disable-everything \
        --disable-ffplay \
        --disable-ffprobe \
        --disable-network \
        --enable-audiotoolbox \
        --enable-libmp3lame \
        --enable-bsf=aac_adtstoasc \
        --enable-decoder='aac,aac_latm,ac3,alac,eac3,flac,h264,hevc,mjpeg,mp3,mpeg1video,mpeg2video,mpeg4,msmpeg4v3,opus,pcm_*,prores,vorbis,vp8,vp9' \
        --enable-demuxer=aac,avi,flac,image2,matroska,mov,mp3,mpegts,ogg,wav \
        --enable-encoder=aac_at,libmp3lame,mp2,mpeg2video \
        --enable-filter=aformat,anull,aresample,format,fps,hflip,null,scale,setsar,transpose,vflip \
        --enable-muxer=ipod,mp3,mp4,mpeg1system \
        --enable-parser=aac,aac_latm,ac3,flac,h264,hevc,mjpeg,mpeg4video,mpegaudio,mpegvideo,opus,vorbis,vp8,vp9 \
        --enable-protocol=file,pipe
    quietly make -j"$jobs" ffmpeg
)
cp "$work/ffmpeg/ffmpeg" "$tools/"

cp "$work/ffmpeg/COPYING.LGPLv2.1" "$tools/Licenses/FFmpeg.txt"
cp "$work/lame-$lame/COPYING" "$tools/Licenses/LAME.txt"
curl -fsSL -o "$tools/Licenses/Deno.txt" "https://raw.githubusercontent.com/denoland/deno/v$deno/LICENSE.md"
# yt-dlp の中で使われているもののライセンスは、_internal/THIRD_PARTY_LICENSES.txt に入っている
curl -fsSL -o "$tools/Licenses/yt-dlp.txt" "https://raw.githubusercontent.com/yt-dlp/yt-dlp/$ytdlp/LICENSE"

[[ "$("$tools/yt-dlp/$ytdlp/yt-dlp_macos" --version)" == "$ytdlp" ]] || fail "yt-dlp を起動できない"
[[ "$("$tools/deno" --version)" == "deno $deno "* ]] || fail "Deno を起動できない"
"$tools/ffmpeg" -version >/dev/null || fail "ffmpeg を起動できない"

cp scripts/fetch-tools.sh "$work/result/"
rm -rf "$result"
mv "$work/result" "$result"
rm -rf "$work"
echo "$result に用意しました（$(du -sh "$result" | cut -f1 | tr -d ' ')）"
