# 手伝ってくれる方へ / Contributing

Issue・Pull Request を歓迎します。 / Issues and pull requests are welcome.

## 方針

- **見るだけ・軽い・常駐しない**。編集機能・常駐・外への通信（計測など）は入れない
- 外部の依存（SwiftPM のパッケージ・CocoaPods など）は入れない。`swiftc` 1 回でビルドできる形を保つ
- 画面の言葉とコードのコメントは日本語（英語の UI への対応は相談のうえで）

## 作り方

```bash
bash scripts/build-app.sh          # dist/Peek.app
open dist/Peek.app                 # 入れずに試す
dist/Peek.app/Contents/MacOS/Peek -root /path/to/folder   # 見るフォルダをその回だけ替える
```

- 画面の確認用に `PEEK_CHECK_DARK=1`・`PEEK_CHECK_QUICK=<語>` などの環境変数がある（`Sources/main.swift`）
- Pull Request の前に、警告なしでビルドが通ることと、変えた画面をライト・ダークの両方で見たことを確かめる

## 版の出し方（管理者）

`CHANGELOG.md` と `scripts/Info.plist` の版を上げてから `git tag vX.Y.Z && git push --tags`。GitHub Actions が Releases に zip を載せる。
