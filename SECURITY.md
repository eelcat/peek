# 安全について / Security Policy

## 報告のしかた / Reporting a vulnerability

安全に関わる問題（見るフォルダの外のファイルが読める、ページから外のアプリが起動できる、など）は、公開の Issue に書かず、
GitHub の [非公開の報告](https://github.com/eelcat/peek/security/advisories/new)（Security → Report a vulnerability）から送ってください。

Please report security issues privately via [GitHub Security Advisories](https://github.com/eelcat/peek/security/advisories/new), not public issues.

## 対象 / Supported versions

最新の版だけを直します。 / Only the latest release receives fixes.

## 設計上の前提 / Design assumptions

- Peek は HTML を JS ごと描く（ブラウザと同じ）。ページは見るフォルダの中の隠しでないファイル（と、AI エージェント用の `.claude`・`.codex` などの中）を読め、HTTPS でネットにつながる。これは仕様で、脆弱性には当たらない
- それを越えて読める・動かせるもの（見るフォルダの外・隠しファイル・ほかのアプリの URL スキームなど）は脆弱性として扱う
