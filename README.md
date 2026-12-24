# Wheelpod

Rockbox を入れた iPod（主に 5th Generation / Video）の音楽を、Mac から管理するアプリです。いまは開発中です。

仕様は [docs/SPEC.md](docs/SPEC.md) にあります。

## ビルドする

macOS 26 以降の Apple Silicon Mac と、Xcode 27 が必要です。`Wheelpod.xcodeproj` を Xcode で開いて実行するか、次のコマンドを使います。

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

コピーや削除のしくみと、一覧の画面の動きを確かめます。コピー先には、ふつうのフォルダと、iPod と同じ FAT32 の仮想ディスク（`build/` に作る）の両方を使います。

## 新しい版を公開する

最初に1回だけ、`scripts/setup-signing.sh` で署名用の証明書と鍵を作ります。公開には [GitHub CLI](https://cli.github.com/)（`gh`）でのログインも必要です。

1. `Config/Version.xcconfig` の番号を上げる
2. 変更点を `docs/releases/<番号>.md` に書く
3. `scripts/test.sh` が成功することを確かめる
4. コミットして GitHub にプッシュする
5. `scripts/release.sh` を実行する（`--dry-run` を付けると、公開の直前で止まる）
