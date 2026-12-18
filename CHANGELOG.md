# 変更履歴 / Changelog

この形式は [Keep a Changelog](https://keepachangelog.com/ja/1.1.0/) に、版の付け方は [Semantic Versioning](https://semver.org/lang/ja/) に従う。

## [1.0.0] - 2026-12-18

初めての公開版。

### 追加
- 選んだフォルダのコード・HTML・SVG・Markdown・PDF・画像・動画・音声を、選ぶだけで表示する（Office などはクイックルック）
- 「最近」（変わった順）・「フォルダ」（木）・「資料」（ノート・決めたこと・調べたこと・図や見本・PDF）の 3 つの一覧と、⌘P のすばやく開く
- プロジェクトの切り替え、お気に入りと分類（`marks.json`・AI エージェントが直してもよい）
- 表示中のファイルが変わったら自動で読み直す
- ヘルプメニュー（README と不具合の報告への入口）
- GitHub Actions でのビルド確認と、タグからの Releases 配布（Apple Silicon・Intel 両対応の zip）

### 安全
- HTML から読めるファイルを、実際の場所（`..`・シンボリックリンクを解決した後）で見るフォルダの中に限る
- ページのリンクから外のアプリへ渡すのは `http`・`https`・`mailto` だけ
- 平文 HTTP の読み込みを許す例外（ATS）を外した
- ページからの保存の名前から、区切り・制御文字・先頭の `.` を除く

[1.0.0]: https://github.com/eelcat/peek/releases/tag/v1.0.0
