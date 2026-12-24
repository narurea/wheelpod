# Wheelpod

Rockbox を入れた iPod（主に 5th Generation / Video）の音楽や動画を、Mac から管理するアプリです。いまは開発中です。

## ダウンロード

**[Wheelpod.dmg をダウンロード](https://github.com/narurea/wheelpod/releases/latest/download/Wheelpod.dmg)**（いつも最新版です）

M1 以降（Apple Silicon）で、macOS 26 以降の Mac が必要です。

1. ダウンロードした `Wheelpod.dmg` を開き、Wheelpod を「Applications」にドラッグします
2. 「アプリケーション」フォルダの Wheelpod を開きます。はじめは警告が出るので、「完了」を押して閉じます（「ゴミ箱に入れる」は押さないでください）
3. システム設定の「プライバシーとセキュリティ」を開き、下のほうにある Wheelpod の「このまま開く」を押します

警告が出るのは、Apple の有料の審査（公証）を受けていないためです。2 と 3 が必要なのは、最初の1回だけです。新しい版には、Wheelpod の設定の画面から更新できます。

## 仕様

仕様は [docs/SPEC.md](docs/SPEC.md) にあります。

リンクから取り込むのは、自分で権利を持っているか、ダウンロードが許可されている曲や動画だけにしてください。

## ビルドする

macOS 26 以降の Apple Silicon Mac と、Xcode 27 が必要です。

最初に、アプリに同梱するツールを `build/AppTools` に用意します。1〜2分かかります。版を変えていなければ、2回目からは何もしません。

```bash
scripts/fetch-tools.sh
```

そのあと、`Wheelpod.xcodeproj` を Xcode で開いて実行するか、次のコマンドを使います。

```bash
xcodebuild -project Wheelpod.xcodeproj -scheme Wheelpod -derivedDataPath build/DerivedData build
```

```bash
open build/DerivedData/Build/Products/Debug/Wheelpod.app
```

## テストする

```bash
scripts/test.sh
```

次のことを確かめます。

- コピーや削除のしくみと、一覧の画面の動き。コピー先には、ふつうのフォルダと、iPod と同じ FAT32 の仮想ディスク（`build/` に作る）の両方を使います
- リンクから曲や動画を取り込む流れと、動画を iPod 用に変換してコピーする流れ。同梱するツールをそのまま動かし、曲や動画は手元だけで動くサーバーから取り込みます

## 新しい版を公開する

最初に1回だけ、`scripts/setup-signing.sh` で署名用の証明書と鍵を作ります。公開には [GitHub CLI](https://cli.github.com/)（`gh`）でのログインも必要です。

1. `Config/Version.xcconfig` の番号を上げる
2. 変更点を `docs/releases/<番号>.md` に書く
3. `scripts/test.sh` が成功することを確かめる
4. コミットして GitHub にプッシュする
5. `scripts/release.sh` を実行する（`--dry-run` を付けると、公開の直前で止まる）

## 同梱しているソフトウェア

曲の取り込みと変換には、次のソフトウェアを使っています。版は `scripts/fetch-tools.sh` で決めていて、ライセンスの全文はアプリの中の `Contents/Resources/Tools/Licenses` にも入っています。

| 名前 | 版 | ライセンス | ソースコード |
|------|------|------|------|
| yt-dlp | 2026.12.12 | Unlicense（同梱している配布版は GPL-3.0-or-later） | [yt-dlp/yt-dlp](https://github.com/yt-dlp/yt-dlp/tree/2026.12.12) |
| Deno | 2.9.10 | MIT | [denoland/deno](https://github.com/denoland/deno/tree/v2.9.10) |
| FFmpeg | 9.1 | LGPL-2.1-or-later | [FFmpeg/FFmpeg](https://github.com/FFmpeg/FFmpeg/tree/n9.1) |
| LAME | 3.100 | LGPL-2.0-or-later | [lame.sourceforge.io](https://sourceforge.net/projects/lame/files/lame/3.100/) |

- yt-dlp と Deno は、公式の配布物から Apple Silicon 用の部分だけを取り出したものです。yt-dlp の中で使われているソフトウェアのライセンスは、`yt-dlp/<版>/_internal/THIRD_PARTY_LICENSES.txt` にあります
- FFmpeg と LAME は、`scripts/fetch-tools.sh` に書いた手順でソースコードからビルドしたものです
- アプリの更新には [Sparkle](https://github.com/sparkle-project/Sparkle)（MIT）を使っています
