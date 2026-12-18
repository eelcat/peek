# Peek

[![build](https://github.com/eelcat/peek/actions/workflows/build.yml/badge.svg)](https://github.com/eelcat/peek/actions/workflows/build.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

> A tiny, read-only file viewer for macOS. Pick a folder and instantly view the code, Markdown, HTML, PDFs and images that you — or your AI coding agents — just made. No editor, no background process, no network calls of its own. Native Swift/AppKit, builds without Xcode. *(The UI is in Japanese.)*

![Peek の画面: 資料の概要に、ノート・決めたこと・図や見本の縮小図が並ぶ](docs/screenshot.jpg)

選んだフォルダ（プロジェクトのフォルダ、またはプロジェクトが並ぶ親のフォルダ）のコード・PDF・画像・HTML・Markdown を、ファイルを選ぶだけで即座に見る Mac の軽いビューア（編集はしない）。AI エージェントが作ったファイルを人が見るための窓で、どのエージェントからでも使える。
目標: 「最近変わったファイル」と ⌘P から 1 操作で開け、種類ごとに正しく表示でき、VS Code より桁違いに軽い（起動 1 秒未満・メモリ 100MB 未満）。
ネイティブ Swift（AppKit）・Xcode 不要・常駐しない（窓を閉じたら終わる）。

## 入れ方

### ダウンロード

[Releases](https://github.com/eelcat/peek/releases/latest) の `Peek.zip` を開き、`Peek.app` を「アプリケーション」へ。macOS 14 以上・Apple Silicon と Intel の両方で動く。

Apple の公証を通していない（自前の ad-hoc 署名）ので、初めて開く時に止められたら「システム設定 → プライバシーとセキュリティ」の「このまま開く」を押す。**このリポジトリの Releases 以外から受け取った Peek.zip は開かない**こと。

### ソースから

- macOS 14 以上（Apple Silicon・Intel どちらでも）
- Command Line Tools（`swiftc` が入っていれば良い。無ければ `xcode-select --install`）。Xcode 本体は要らない

```bash
git clone https://github.com/eelcat/peek.git && cd peek
bash scripts/build-app.sh --install   # dist/Peek.app を作り /Applications へ入れて起動
bash scripts/build-app.sh             # 入れずに作るだけ（open dist/Peek.app で試せる）
bash scripts/build-app.sh --zip       # ほかの Mac へ渡す用の dist/Peek.zip（USB など）
```

`--zip` の zip はビルドした Mac と同じ種類（Apple Silicon か Intel）向け。両方で動く 1 本にする時は `PEEK_UNIVERSAL=1 bash scripts/build-app.sh --zip`。

## 使い方

```bash
open -a Peek path/to/file             # ファイルを指定して開く
```

- 初めて開くと「見るフォルダ」を聞く。後から替える時はメニュー「Peek → 見るフォルダを選ぶ…」

## AI エージェントから使う

Claude Code・Codex・Cursor・Gemini CLI など、シェルを使えるエージェントなら同じ。プロジェクトの `AGENTS.md`（や `CLAUDE.md`）に下の 1 行を書いておくと、作った物を人に見せる時に使う。

```
人に見せるファイル（HTML・Markdown・PDF・画像）は `open -a Peek <ファイル>` で開く。
```

- 「資料 → ノート」に並ぶ説明のファイル: `README.md`・`AGENTS.md`・`CLAUDE.md`・`GEMINI.md`
- 一覧に出る隠しフォルダ: `.claude`・`.codex`・`.cursor`・`.gemini`・`.agents`・`.windsurf`・`.github`・`.skills`
- 「資料 → 図・見本」に並ぶのは、名前が `.artifact.html` で終わる HTML。替える時は `defaults write io.github.eelcat.peek figureSuffixes -array .artifact.html .figure.html`
- ノートのフォルダ（中の `projects/README.md`・`decisions/`・`research/` を読む）は既定で `vault`。替える時は `defaults write io.github.eelcat.peek notesDir <見るフォルダからの相対>`。無ければその種類は出ない
- 分類とお気に入りは `~/Library/Application Support/Peek/marks.json`（エージェントが直してよい・窓に戻ると読み直す）

- 左上: プロジェクトの切り替え（`vault/projects/README.md` に載っているフォルダを最近触った順・ノートの無いフォルダは「その他のフォルダ」。この一覧が無いフォルダでは、見るフォルダそのものを 1 つのプロジェクトとして扱い、直下のフォルダで絞れる）。選ぶと 最近・フォルダ・資料・⌘P がそのプロジェクトだけになる。別のプロジェクトのファイルを外から開くと切り替わる
- 左: 「最近」= 最近変わった順（同じフォルダは 4 件まで・残りは「ほか N 件を表示」）／「フォルダ」= 木／「資料」= 種類と件数だけ（概要・ノート・決めたこと・調べたこと・図や見本・手順書と PDF・公開した物）
- 資料の右: 概要＝種類ごとの新しい物（図・見本と PDF は縮小図 1 段）／種類＝全部を新しい順・月の小見出し・題は切らない・右上で絞り込み（図・見本と PDF は縮小図で並べる）。開くと「‹ 一覧」（⌘[）で戻り、「前・次」（⌘↑ ⌘↓）で隣の件へ
  - 図・見本と PDF: 題の右に分類が横に並び、押して絞り込む（入りきらない分は右端の「ほか」・狭い窓では全部が「ほか」に畳まれる）。右上で並び替え（分類ごと・更新順・名前順）。☆でお気に入り（左の「★ お気に入り」と概要の先頭に出る）。縮小図の右クリックで分類の付け替え。保存先は `~/Library/Application Support/Peek/marks.json`（見るフォルダからの相対パスが鍵・窓に戻った時に読み直すので Claude が直してもよい）
  - 縮小図: PDF はクイックルック。HTML はクイックルックだと JS が動かないので、見えない WebView で描いて撮り `~/Library/Caches/io.github.eelcat.peek/thumbs` に残す（更新日時が同じ間は作り直さない）。PDF は `latest` フォルダがあればそこだけ・同じ名前の PDF は新しい 1 つだけ
  - ノート＝vault のプロジェクトノート・README・CLAUDE.md／決めたこと＝vault/decisions（frontmatter の `project:` か名前）／調べたこと＝vault/research／図や見本＝`*.artifact.html`（アーティファクトの正本・名前は `<title>`）／公開した物＝ノートの「索引:」の URL
- ⌘P: ファイル名の一部で見るフォルダ全体（プロジェクトを選んでいればその中）から開く（文字が順に含まれていれば当たる）
- ↑↓: 一覧の前後へ。表示はすぐ替わる。ダブルクリックは既定のアプリで開く。⌘1〜3 で 最近／フォルダ／資料
- ⌘U: 表示 ⇄ ソース（HTML・Markdown・SVG）／⌥Z: 折り返し／⌘＋ ⌘− ⌘0: 拡大縮小
- 表示中のファイルが変わったら自動で読み直す

## 種類ごとの表示

| 種類 | 表示 |
|---|---|
| コード・テキスト | 行番号・色分け（1MB 超は色分けなし）・UTF-8 / Shift_JIS |
| HTML・SVG | WebView で実物を描画（同じフォルダの CSS・JS・画像も読む） |
| Markdown | 見出し・表・コードを整形 |
| PDF | 頁の縮小一覧・頁番号・拡大縮小 |
| 画像・動画・音声 | 拡大縮小／再生バー |
| Office・Keynote ほか | macOS のクイックルック |

## 作り

- `Sources/` を `swiftc` で 1 本にまとめる（SwiftPM・Xcode なし）。`scripts/build-app.sh`
- 一覧は起動時と見るフォルダの変化（FSEvents）で読み直す。除外: 隠しフォルダ（上の AI エージェントの物は見る）・`node_modules`・`.claude/worktrees`・`.app` の中身ほか（`Sources/FileIndex.swift`）
- 「最近」と ⌘P に入れたくない最上段のフォルダ（フォルダの木では見られる）: `defaults write io.github.eelcat.peek indexExclude -array <フォルダ名> ...`
- 設定をその回だけ替えて開く: `Peek.app/Contents/MacOS/Peek -root <フォルダ>`（確かめ用）

## ノートのフォルダ（任意）

見るフォルダの中に `vault/projects/README.md`（`vault` は `notesDir` で替えられる）があると、そこに載ったフォルダをプロジェクトとして扱う。1 行の形:

```
- [[projects/myapp|myapp]] — `myapp/` — 一覧に出る短い説明
```

- `vault/projects/myapp.md` があれば「ノート」に出る。その中の `- 索引: https://claude.ai/...` の行は「公開した物」に出る
- `vault/decisions/`・`vault/research/` の `.md`・`.html` は、frontmatter の `project: myapp` か、名前（`2026-01-01-myapp-...`）でプロジェクトに振り分ける
- この形のファイルが無ければ、見るフォルダ直下のフォルダがそのままプロジェクトになる

## 安全について

- Peek 自身は外へ通信しない（アカウント・計測なし）。設定は `defaults`、お気に入りは `~/Library/Application Support/Peek/marks.json`、縮小図は `~/Library/Caches/io.github.eelcat.peek/thumbs` にだけ書く
- HTML・SVG はブラウザと同じく JS を動かして描く（「資料」の縮小図を作る時も）。ページは見るフォルダの中のファイル（隠しファイルと隠しフォルダの中は除く。ただし上に書いた AI エージェント用の `.claude` などは読める。見るフォルダの外にあるファイルを開いた時はその親フォルダ）を読め、HTTPS でネットにもつながる。つまり**ページの JS は、読めたファイルの中身を外へ送ることもできる**。出どころの分からない HTML は見るフォルダに置かない・開かないこと（秘密の情報を置いているなら特に）
- 平文の HTTP は読み込まない。ページの中の移動は `peek:`・`https:`・`http:`（読み込み不可）・`data:`・`blob:`・`about:` だけ。リンクは、ファイルなら Peek で、`http`・`https`・`mailto` だけ既定のアプリで開く（ほかのアプリを呼ぶ URL は無視する）
- ページの保存領域（localStorage など）は Peek の WebKit のデータ（`~/Library/WebKit/io.github.eelcat.peek` など）に残る
- ページからの保存（`<a download>` など）は「ダウンロード」フォルダに入る
- 一覧と ⌘P には `.env` などの隠し**ファイル**も名前が出る（開けば中身も見える。隠しフォルダは上に書いた AI エージェントの物だけ）。画面共有の時は注意
- 問題を見つけたら [SECURITY.md](SECURITY.md) の方法で知らせてほしい

## 手伝う / 変更履歴

[CONTRIBUTING.md](CONTRIBUTING.md)・[CHANGELOG.md](CHANGELOG.md)。不具合や提案は [Issues](https://github.com/eelcat/peek/issues) へ（アプリのメニュー「ヘルプ → 不具合を報告…」からも開ける）。

## ライセンス

[MIT](LICENSE)
