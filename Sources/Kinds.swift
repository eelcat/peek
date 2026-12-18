import Foundation

enum FileKind {
    case code, html, svg, markdown, pdf, image, media, quicklook

    /// 表示 ⇄ ソースを切り替えられる種類
    var hasSource: Bool { self == .html || self == .svg || self == .markdown }
}

enum Kinds {
    static let image: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "ico", "icns", "avif"]
    static let media: Set<String> = ["mp4", "mov", "m4v", "mp3", "m4a", "wav", "aif", "aiff", "caf", "aac", "flac"]
    static let quicklook: Set<String> = ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "numbers", "pages", "rtf", "rtfd",
                                         "epub", "zip", "dmg", "ttf", "otf", "woff", "woff2", "usdz", "webarchive", "sqlite", "db"]
    static let markdown: Set<String> = ["md", "markdown", "mdown"]
    static let html: Set<String> = ["html", "htm", "xhtml"]
    /// 最初から折り返して読む文章の種類
    static let prose: Set<String> = ["md", "markdown", "mdown", "txt", "text", "log", "rst"]

    static func of(_ url: URL) -> FileKind {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if ext == "svg" { return .svg }
        if html.contains(ext) { return .html }
        if markdown.contains(ext) { return .markdown }
        if image.contains(ext) { return .image }
        if media.contains(ext) { return .media }
        if quicklook.contains(ext) { return .quicklook }
        return .code   // 中身を読んで文字でなければクイックルックへ回す
    }

    private static let names: [String: String] = [
        "js": "JavaScript", "mjs": "JavaScript", "cjs": "JavaScript", "jsx": "JavaScript (JSX)",
        "ts": "TypeScript", "tsx": "TypeScript (TSX)", "swift": "Swift", "py": "Python", "rb": "Ruby",
        "go": "Go", "rs": "Rust", "php": "PHP", "java": "Java", "kt": "Kotlin", "c": "C", "h": "C ヘッダ",
        "cpp": "C++", "m": "Objective-C", "cs": "C#", "sql": "SQL", "sh": "シェル", "bash": "シェル", "zsh": "シェル",
        "json": "JSON", "jsonc": "JSON", "yml": "YAML", "yaml": "YAML", "toml": "TOML", "xml": "XML", "plist": "plist",
        "css": "CSS", "scss": "SCSS", "html": "HTML", "htm": "HTML", "svg": "SVG", "md": "Markdown", "markdown": "Markdown",
        "txt": "テキスト", "log": "ログ", "csv": "CSV", "tsv": "TSV", "pdf": "PDF", "vue": "Vue", "svelte": "Svelte",
    ]

    static func label(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if let n = names[ext] { return n }
        return ext.isEmpty ? "ファイル" : ext.uppercased()
    }
}

struct TextResult {
    var text = ""
    var binary = false
    var lines = 0
    var truncated = false
    var sjis = false
}

enum TextLoader {
    static let cap = 8 * 1024 * 1024

    static func load(_ url: URL) -> TextResult {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return TextResult(binary: true) }
        defer { try? fh.close() }
        let all = (try? fh.read(upToCount: cap + 1)) ?? Data()
        let truncated = all.count > cap
        let d = truncated ? all.prefix(cap) : all
        let head = d.prefix(8192)
        let utf16BOM = head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF])
        if !utf16BOM && head.contains(0) { return TextResult(binary: true) }

        var r = TextResult(truncated: truncated)
        if utf16BOM, let s = String(data: d, encoding: .utf16) {
            r.text = s
        } else if let s = String(data: d, encoding: .utf8) {
            r.text = s
        } else if truncated, let s = utf8Trimmed(d) {
            r.text = s
        } else if let s = String(data: d, encoding: .shiftJIS) {
            r.text = s
            r.sjis = true
        } else {
            r.text = String(decoding: d, as: UTF8.self)
        }
        if r.text.hasPrefix("\u{FEFF}") { r.text.removeFirst() }
        let newlines = d.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
        r.lines = d.isEmpty ? 0 : newlines + (d.last == 10 ? 0 : 1)   // 末尾の改行は行に数えない
        return r
    }

    /// 途中で切ったせいで末尾の多バイト文字が欠けた時は、最大 3 バイト削って読み直す
    private static func utf8Trimmed(_ d: Data) -> String? {
        for cut in 1...3 where d.count > cut {
            if let s = String(data: d.dropLast(cut), encoding: .utf8) { return s }
        }
        return nil
    }
}
