import AppKit

enum TokenKind { case keyword, string, comment, number, type, tag, attr, heading }

struct LangSpec {
    var keywords: Set<String> = []
    var line: [String] = []
    var block: [(String, String)] = []
    var quotes: Set<UInt16> = [34, 39]          // " '
    var multiline: Set<UInt16> = []             // ` など改行をまたぐ引用
    var triple = false                          // """ ''' （Python・Swift）
    var caseInsensitive = false
    var dollarVars = false
    var atWords = false
    var upperTypes = true
    var markup = false
    var markdown = false
}

/// 行番号つきコード表示の色分け。正規表現を使わず 1 回なめるだけ（大きいファイルでも速い）。
enum Highlighter {
    // MARK: 色（Xcode の既定に近い・ライト／ダーク）
    private static func dyn(_ l: (CGFloat, CGFloat, CGFloat), _ d: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(name: nil) { ap in
            let dark = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = dark ? d : l
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
    private static let colors: [TokenKind: NSColor] = [
        .keyword: dyn((0.61, 0.14, 0.58), (0.99, 0.37, 0.64)),
        .string: dyn((0.77, 0.10, 0.09), (0.99, 0.42, 0.36)),
        .comment: dyn((0.40, 0.45, 0.50), (0.48, 0.53, 0.58)),
        .number: dyn((0.11, 0.00, 0.81), (0.82, 0.75, 0.41)),
        .type: dyn((0.22, 0.00, 0.63), (0.82, 0.66, 1.00)),
        .tag: dyn((0.04, 0.31, 0.47), (0.36, 0.85, 1.00)),
        .attr: dyn((0.51, 0.42, 0.16), (0.99, 0.56, 0.25)),
        .heading: dyn((0.04, 0.31, 0.47), (0.36, 0.85, 1.00)),
    ]
    static func color(_ k: TokenKind) -> NSColor { colors[k] ?? .textColor }

    // MARK: 言語
    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    private static let js = LangSpec(
        keywords: words("break case catch class const continue debugger default delete do else enum export extends false finally for function if import in instanceof let new null return super switch this throw true try typeof var void while with yield async await of static get set undefined interface type implements private protected public readonly abstract declare namespace as from satisfies keyof infer never unknown any boolean number string symbol"),
        line: ["//"], block: [("/*", "*/")], multiline: [96])
    private static let swift = LangSpec(
        keywords: words("actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func guard if import in init inout internal is lazy let mutating nil nonisolated open operator override private protocol public repeat rethrows return self Self some static struct subscript super switch throw throws true try typealias var weak where while"),
        line: ["//"], block: [("/*", "*/")], quotes: [34], triple: true, atWords: true)
    private static let python = LangSpec(
        keywords: words("False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield self match case"),
        line: ["#"], triple: true, atWords: true)
    private static let go = LangSpec(
        keywords: words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var nil true false"),
        line: ["//"], block: [("/*", "*/")], multiline: [96])
    private static let rust = LangSpec(
        keywords: words("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"),
        line: ["//"], block: [("/*", "*/")], quotes: [34])
    private static let clike = LangSpec(
        keywords: words("auto break case catch char class const continue default delete do double else enum extends extern false final finally float for fun goto if implements import in inline int interface long namespace new null nullptr object override package private protected public return short signed sizeof static struct super switch this throw true try typedef typename union unsigned using val var virtual void volatile when while"),
        line: ["//"], block: [("/*", "*/")], atWords: true)
    private static let php = LangSpec(
        keywords: words("abstract and array as break case catch class const continue declare default do echo else elseif empty endforeach endif extends false final finally fn for foreach function global if implements include interface isset match namespace new null or private protected public require require_once return static switch this throw trait true try use var while yield"),
        line: ["//", "#"], block: [("/*", "*/")], dollarVars: true)
    private static let ruby = LangSpec(
        keywords: words("alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield require attr_accessor lambda proc puts"),
        line: ["#"])
    private static let sql = LangSpec(
        keywords: words("select from where insert into values update set delete create table index view drop alter add column primary key foreign references not null default unique and or in is like between join left right inner outer on as group by order having limit offset union all distinct case when then else end exists if begin commit rollback transaction pragma integer text real blob varchar int boolean with returning conflict do nothing replace trigger"),
        line: ["--"], block: [("/*", "*/")], caseInsensitive: true, upperTypes: false)
    private static let shell = LangSpec(
        keywords: words("if then else elif fi for while until do done case esac in function return local export echo exit set unset source alias readonly shift true false cd"),
        line: ["#"], dollarVars: true, upperTypes: false)
    private static let css = LangSpec(keywords: words("important inherit initial none auto"), line: [], block: [("/*", "*/")], atWords: true, upperTypes: false)
    private static let scss = LangSpec(keywords: words("important inherit initial none auto"), line: ["//"], block: [("/*", "*/")], dollarVars: true, atWords: true, upperTypes: false)
    private static let json = LangSpec(keywords: words("true false null"), line: ["//"], block: [("/*", "*/")], quotes: [34], upperTypes: false)
    private static let conf = LangSpec(keywords: words("true false null yes no on off"), line: ["#"], upperTypes: false)
    private static let markup = LangSpec(markup: true)
    private static let md = LangSpec(markdown: true)

    static func spec(for url: URL) -> LangSpec? {
        let name = url.lastPathComponent.lowercased()
        if name == "dockerfile" || name == "makefile" || name.hasPrefix(".env") || name == ".gitignore" { return conf }
        switch url.pathExtension.lowercased() {
        case "js", "mjs", "cjs", "jsx", "ts", "tsx", "mts", "cts": return js
        case "swift": return swift
        case "py": return python
        case "go": return go
        case "rs": return rust
        case "c", "h", "cpp", "hpp", "cc", "m", "mm", "java", "kt", "kts", "cs", "dart", "scala", "groovy", "gradle": return clike
        case "php": return php
        case "rb", "rake", "gemspec": return ruby
        case "sql": return sql
        case "sh", "bash", "zsh", "fish", "command": return shell
        case "css", "less": return css
        case "scss", "sass": return scss
        case "json", "jsonc", "json5", "webmanifest": return json
        case "yml", "yaml", "toml", "ini", "conf", "cfg", "properties", "env": return conf
        case "html", "htm", "xhtml", "xml", "svg", "plist", "vue", "svelte": return markup
        case "md", "markdown", "mdown": return md
        default: return nil
        }
    }

    // MARK: 字句

    private static func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
    private static func isUpper(_ c: UInt16) -> Bool { c >= 65 && c <= 90 }
    private static func isIdentStart(_ c: UInt16) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c > 127 }
    private static func isIdent(_ c: UInt16) -> Bool { isIdentStart(c) || isDigit(c) }

    static func tokens(_ s: [UInt16], _ L: LangSpec) -> [(NSRange, TokenKind)] {
        if L.markup { return markupTokens(s, 0, s.count) }
        if L.markdown { return markdownTokens(s) }
        return codeTokens(s, 0, s.count, L)
    }

    private static func starts(_ s: [UInt16], _ pat: [UInt16], _ j: Int, _ end: Int) -> Bool {
        guard j + pat.count <= end else { return false }
        for k in 0..<pat.count where s[j + k] != pat[k] { return false }
        return true
    }

    private static func codeTokens(_ s: [UInt16], _ from: Int, _ end: Int, _ L: LangSpec) -> [(NSRange, TokenKind)] {
        var out: [(NSRange, TokenKind)] = []
        out.reserveCapacity((end - from) / 12)
        let lineC = L.line.map { Array($0.utf16) }
        let blockC = L.block.map { (Array($0.0.utf16), Array($0.1.utf16)) }
        var i = from
        func add(_ a: Int, _ b: Int, _ k: TokenKind) { out.append((NSRange(location: a, length: b - a), k)) }
        while i < end {
            let c = s[i]
            if let lc = lineC.first(where: { starts(s, $0, i, end) }) {
                var j = i + lc.count
                while j < end && s[j] != 10 { j += 1 }
                add(i, j, .comment); i = j; continue
            }
            if let bc = blockC.first(where: { starts(s, $0.0, i, end) }) {
                var j = i + bc.0.count
                while j < end && !starts(s, bc.1, j, end) { j += 1 }
                j = min(end, j + bc.1.count)
                add(i, j, .comment); i = j; continue
            }
            if L.triple && (c == 34 || c == 39) && i + 2 < end && s[i + 1] == c && s[i + 2] == c {
                var j = i + 3
                while j + 2 < end && !(s[j] == c && s[j + 1] == c && s[j + 2] == c) { j += 1 }
                j = min(end, j + 3)
                add(i, j, .string); i = j; continue
            }
            if L.quotes.contains(c) || L.multiline.contains(c) {
                let multi = L.multiline.contains(c)
                var j = i + 1
                while j < end {
                    let d = s[j]
                    if d == 92 { j += 2; continue }        // \ の次は飛ばす
                    if d == c { j += 1; break }
                    if d == 10 && !multi { break }
                    j += 1
                }
                j = min(j, end)
                add(i, j, .string); i = j; continue
            }
            if isDigit(c) && (i == from || !isIdent(s[i - 1])) {
                var j = i + 1
                while j < end && (isIdent(s[j]) || s[j] == 46) { j += 1 }
                add(i, j, .number); i = j; continue
            }
            if isIdentStart(c) || (L.dollarVars && c == 36) || (L.atWords && c == 64) {
                var j = i + 1
                while j < end && (isIdent(s[j]) || (c == 64 && s[j] == 45)) { j += 1 }
                if c == 36 { add(i, j, .attr) }
                else if c == 64 { add(i, j, .keyword) }
                else if c <= 127 {
                    var w = String(utf16CodeUnits: Array(s[i..<j]), count: j - i)
                    if L.caseInsensitive { w = w.lowercased() }
                    if L.keywords.contains(w) { add(i, j, .keyword) }
                    else if L.upperTypes && isUpper(c) { add(i, j, .type) }
                }
                i = j; continue
            }
            i += 1
        }
        return out
    }

    /// HTML・XML。<script> と <style> の中は JS・CSS として色分けする
    private static func markupTokens(_ s: [UInt16], _ from: Int, _ end: Int) -> [(NSRange, TokenKind)] {
        var out: [(NSRange, TokenKind)] = []
        func add(_ a: Int, _ b: Int, _ k: TokenKind) { out.append((NSRange(location: a, length: b - a), k)) }
        let cOpen = Array("<!--".utf16), cClose = Array("-->".utf16)
        var i = from
        while i < end {
            if starts(s, cOpen, i, end) {
                var j = i + 4
                while j < end && !starts(s, cClose, j, end) { j += 1 }
                j = min(end, j + 3)
                add(i, j, .comment); i = j; continue
            }
            guard s[i] == 60, i + 1 < end else { i += 1; continue }   // <
            let n = s[i + 1]
            guard isIdentStart(n) || n == 47 || n == 33 || n == 63 else { i += 1; continue }
            var j = i + 1
            if n == 47 || n == 33 || n == 63 { j += 1 }
            let nameStart = j
            while j < end && (isIdent(s[j]) || s[j] == 45 || s[j] == 58 || s[j] == 46) { j += 1 }
            let tagName = String(utf16CodeUnits: Array(s[nameStart..<j]), count: j - nameStart).lowercased()
            add(i, j, .tag)
            // 属性
            while j < end && s[j] != 62 {
                let c = s[j]
                if c == 34 || c == 39 {
                    var k = j + 1
                    while k < end && s[k] != c { k += 1 }
                    k = min(end, k + 1)
                    add(j, k, .string); j = k; continue
                }
                if isIdentStart(c) {
                    var k = j + 1
                    while k < end && (isIdent(s[k]) || s[k] == 45 || s[k] == 58) { k += 1 }
                    add(j, k, .attr); j = k; continue
                }
                if c == 47 || c == 63 { add(j, j + 1, .tag) }
                j += 1
            }
            if j < end { add(j, j + 1, .tag); j += 1 }
            i = j
            // <script> / <style> の中身
            if n != 47 && (tagName == "script" || tagName == "style") {
                let close = Array("</\(tagName)".utf16)
                var k = i
                // 大文字の </SCRIPT> も閉じとして見る（A-Z を小文字にして比べる）
                func closes(at j: Int) -> Bool {
                    guard j + close.count <= end else { return false }
                    for m in 0..<close.count {
                        var c = s[j + m]
                        if c >= 65 && c <= 90 { c += 32 }
                        if c != close[m] { return false }
                    }
                    return true
                }
                while k < end && !closes(at: k) { k += 1 }
                let inner = tagName == "script" ? js : css
                out.append(contentsOf: codeTokens(s, i, k, inner))
                i = k
            }
        }
        return out
    }

    /// Markdown のソース: 見出し・コードの囲み・`コード`
    private static func markdownTokens(_ s: [UInt16]) -> [(NSRange, TokenKind)] {
        var out: [(NSRange, TokenKind)] = []
        var i = 0
        var inFence = false
        let n = s.count
        while i < n {
            var e = i
            while e < n && s[e] != 10 { e += 1 }
            var k = i
            while k < e && s[k] == 32 { k += 1 }
            let isFence = k + 2 < e && ((s[k] == 96 && s[k + 1] == 96 && s[k + 2] == 96) || (s[k] == 126 && s[k + 1] == 126 && s[k + 2] == 126))
            if isFence || inFence {
                out.append((NSRange(location: i, length: e - i), .comment))
                if isFence { inFence.toggle() }
            } else if k < e && s[k] == 35 {
                out.append((NSRange(location: i, length: e - i), .heading))
            } else if i == 0 && e - i == 3 && s[i] == 45 && s[i + 1] == 45 && s[i + 2] == 45 {
                out.append((NSRange(location: i, length: 3), .comment))
            } else {
                var j = i
                while j < e {
                    if s[j] == 96 {
                        var m = j + 1
                        while m < e && s[m] != 96 { m += 1 }
                        if m < e { out.append((NSRange(location: j, length: m - j + 1), .string)); j = m + 1; continue }
                    }
                    j += 1
                }
            }
            i = e + 1
        }
        return out
    }
}
