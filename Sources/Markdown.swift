import Foundation

/// Markdown を読むための HTML にする（見出し・リスト・表・コード・引用・Obsidian の [[リンク]] と callout・frontmatter）。
enum Markdown {
    static func page(_ src: String, title: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="color-scheme" content="light dark"><title>\(esc(title))</title>
        <style>\(css)</style></head><body><main>
        \(body(src))
        </main></body></html>
        """
    }

    private static let css = """
    :root{--fg:#1d1d1f;--muted:#6e6e73;--line:#d2d2d7;--soft:#f3f3f5;--link:#0066cc;--bg:#fff;--mark:#ffe58a}
    @media (prefers-color-scheme:dark){:root{--fg:#e8e8ed;--muted:#a1a1a6;--line:#3a3a3c;--soft:#2a2a2c;--link:#4ea1ff;--bg:#1e1e1e;--mark:#6b5a00}}
    html{background:var(--bg)}
    body{margin:0;color:var(--fg);font:15px/1.8 -apple-system,"Hiragino Sans",sans-serif}
    main{max-width:820px;margin:0 auto;padding:28px 40px 96px}
    h1{font-size:1.75em;line-height:1.35;margin:.2em 0 .8em}
    h2{font-size:1.35em;line-height:1.4;margin:2em 0 .7em;padding-bottom:.3em;border-bottom:1px solid var(--line)}
    h3{font-size:1.12em;margin:1.7em 0 .5em} h4,h5,h6{font-size:1em;margin:1.4em 0 .4em}
    p,ul,ol,table,pre,blockquote{margin:0 0 1em}
    ul,ol{padding-left:1.6em} li{margin:.25em 0} li>ul,li>ol{margin:.25em 0 0}
    li.task{list-style:none;margin-left:-1.4em} li.task input{margin:0 .5em 0 0;vertical-align:-1px}
    a{color:var(--link);text-decoration:none} a:hover{text-decoration:underline}
    code{font:13px/1.6 ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--soft);padding:.1em .35em;border-radius:3px}
    pre{background:var(--soft);padding:12px 16px;overflow:auto} pre code{background:none;padding:0}
    blockquote{background:var(--soft);padding:.7em 1em;color:var(--muted)} blockquote>:last-child{margin-bottom:0}
    blockquote .ctitle{font-weight:600;color:var(--fg);margin-bottom:.3em}
    table{border-collapse:collapse;display:block;overflow:auto;max-width:100%}
    th,td{border:1px solid var(--line);padding:6px 12px;text-align:left;vertical-align:top} th{background:var(--soft);font-weight:600}
    hr{border:0;border-top:1px solid var(--line);margin:2em 0}
    img{max-width:100%} mark{background:var(--mark);color:inherit}
    .front{font-size:13px;color:var(--muted);margin:0 0 2em;display:table} .front td{border:0;padding:1px 16px 1px 0}
    .wl{color:var(--link)}
    """

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func trim(_ s: Substring) -> String { s.trimmingCharacters(in: .whitespaces) }
    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
    private static func indent(_ s: String) -> Int {
        var n = 0
        for c in s { if c == " " { n += 1 } else if c == "\t" { n += 4 } else { break } }
        return n
    }

    static func body(_ src: String) -> String {
        var lines = src.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out = ""
        // frontmatter
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            var rows = ""
            for l in lines[1..<end] {
                guard let c = l.firstIndex(of: ":"), !l.hasPrefix(" ") else { continue }
                rows += "<tr><td>\(esc(trim(l[..<c])))</td><td>\(esc(trim(l[l.index(after: c)...])))</td></tr>"
            }
            if !rows.isEmpty { out += "<table class=\"front\">\(rows)</table>\n" }
            lines.removeSubrange(0...end)
        }
        out += blocks(lines)
        return out
    }

    private static func blocks(_ lines: [String]) -> String {
        var out = ""
        var para: [String] = []
        func flush() {
            if !para.isEmpty { out += "<p>" + inline(para.joined(separator: "\n")) + "</p>\n"; para = [] }
        }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let t = trim(line)
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix(3))
                var code: [String] = []
                i += 1
                while i < lines.count && !trim(lines[i]).hasPrefix(fence) { code.append(lines[i]); i += 1 }
                i += 1
                out += "<pre><code>" + esc(code.joined(separator: "\n")) + "</code></pre>\n"
                continue
            }
            if t.isEmpty { flush(); i += 1; continue }
            if let h = heading(t) {
                flush()
                out += "<h\(h.level)>\(inline(h.text))</h\(h.level)>\n"
                i += 1; continue
            }
            if isRule(t) { flush(); out += "<hr>\n"; i += 1; continue }
            if t.contains("|"), i + 1 < lines.count, isTableSep(lines[i + 1]) {
                flush()
                out += table(lines, &i)
                continue
            }
            if t.hasPrefix(">") {
                flush()
                var inner: [String] = []
                while i < lines.count, trim(lines[i]).hasPrefix(">") {
                    var s = trim(lines[i]).dropFirst()
                    if s.hasPrefix(" ") { s = s.dropFirst() }
                    inner.append(String(s)); i += 1
                }
                var title = ""
                if let first = inner.first, first.hasPrefix("[!"), let close = first.firstIndex(of: "]") {
                    let kind = first[first.index(first.startIndex, offsetBy: 2)..<close]
                    let rest = trim(first[first.index(after: close)...]).trimmingCharacters(in: CharacterSet(charactersIn: "+-")).trimmingCharacters(in: .whitespaces)
                    title = "<div class=\"ctitle\">\(inline(rest.isEmpty ? kind.capitalized : rest))</div>"
                    inner.removeFirst()
                }
                out += "<blockquote>\(title)\(blocks(inner))</blockquote>\n"
                continue
            }
            if listItem(line) != nil {
                flush()
                out += list(lines, &i, indent(line))
                continue
            }
            if t.hasPrefix("<"), let n = t.dropFirst().first, n.isLetter || n == "!" || n == "/" {
                flush()
                while i < lines.count, !trim(lines[i]).isEmpty { out += lines[i] + "\n"; i += 1 }
                continue
            }
            para.append(line)
            i += 1
        }
        flush()
        return out
    }

    private static func heading(_ t: String) -> (level: Int, text: String)? {
        var n = 0
        for c in t { if c == "#" { n += 1 } else { break } }
        guard n >= 1, n <= 6 else { return nil }
        let rest = t.dropFirst(n)
        guard rest.isEmpty || rest.hasPrefix(" ") else { return nil }
        return (n, trim(rest).trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ t: String) -> Bool {
        let s = t.replacingOccurrences(of: " ", with: "")
        guard s.count >= 3, let c = s.first, "-*_".contains(c) else { return false }
        return s.allSatisfy { $0 == c }
    }

    private static func cells(_ line: String) -> [String] {
        var t = trim(line)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        return t.components(separatedBy: "|").map { trim($0) }
    }

    private static func isTableSep(_ line: String) -> Bool {
        let cs = cells(line)
        guard !cs.isEmpty else { return false }
        return cs.allSatisfy { c in !c.isEmpty && c.allSatisfy { "-: ".contains($0) } && c.contains("-") }
    }

    private static func table(_ lines: [String], _ i: inout Int) -> String {
        let head = cells(lines[i])
        let aligns = cells(lines[i + 1]).map { c -> String in
            if c.hasPrefix(":") && c.hasSuffix(":") { return " style=\"text-align:center\"" }
            if c.hasSuffix(":") { return " style=\"text-align:right\"" }
            return ""
        }
        func al(_ k: Int) -> String { k < aligns.count ? aligns[k] : "" }
        var out = "<table><thead><tr>"
        for (k, c) in head.enumerated() { out += "<th\(al(k))>\(inline(c))</th>" }
        out += "</tr></thead><tbody>"
        i += 2
        while i < lines.count, lines[i].contains("|"), !trim(lines[i]).isEmpty {
            out += "<tr>"
            for (k, c) in cells(lines[i]).enumerated() { out += "<td\(al(k))>\(inline(c))</td>" }
            out += "</tr>"
            i += 1
        }
        return out + "</tbody></table>\n"
    }

    private static func listItem(_ line: String) -> (indent: Int, ordered: Bool, text: String)? {
        let ind = indent(line)
        let t = trim(line)
        if let f = t.first, "-*+".contains(f), t.dropFirst().hasPrefix(" ") {
            return (ind, false, String(t.dropFirst(2)))
        }
        var digits = 0
        for c in t { if c.isASCII && c.isNumber { digits += 1 } else { break } }
        if digits > 0 && digits < 10 {
            let rest = t.dropFirst(digits)
            if (rest.hasPrefix(". ") || rest.hasPrefix(") ")) { return (ind, true, String(rest.dropFirst(2))) }
        }
        return nil
    }

    private static func list(_ lines: [String], _ i: inout Int, _ base: Int) -> String {
        guard let first = listItem(lines[i]) else { return "" }
        let tag = first.ordered ? "ol" : "ul"
        var out = "<\(tag)>"
        while i < lines.count, let it = listItem(lines[i]), it.indent >= base, it.indent < base + 2 {
            i += 1
            var content = it.text
            var sub = ""
            while i < lines.count {
                let l = lines[i]
                if trim(l).isEmpty {
                    if i + 1 < lines.count, indent(lines[i + 1]) > base, !trim(lines[i + 1]).isEmpty { i += 1; continue }
                    break
                }
                if let nested = listItem(l) {
                    if nested.indent > base { sub += list(lines, &i, nested.indent); continue }
                    break
                }
                if indent(l) > base { content += "\n" + trim(l); i += 1; continue }
                break
            }
            if content.hasPrefix("[ ] ") || content.hasPrefix("[x] ") || content.hasPrefix("[X] ") {
                let done = !content.hasPrefix("[ ]")
                out += "<li class=\"task\"><input type=\"checkbox\" disabled\(done ? " checked" : "")>\(inline(String(content.dropFirst(4))))\(sub)</li>"
            } else {
                out += "<li>\(inline(content))\(sub)</li>"
            }
        }
        return out + "</\(tag)>"
    }

    // MARK: 行の中

    /// `コード` は先に目印に置き換えてから太字などを当て、最後に戻す（**太字の中の `コード`** も崩れない）
    static func inline(_ s: String) -> String {
        var codes: [String] = []
        var text = ""
        var rest = Substring(s)
        while let a = rest.firstIndex(of: "`") {
            text += rest[..<a]
            let after = rest.index(after: a)
            if let b = rest[after...].firstIndex(of: "`") {
                text += "\u{E000}\(codes.count)\u{E001}"
                codes.append("<code>" + esc(String(rest[after..<b])) + "</code>")
                rest = rest[rest.index(after: b)...]
            } else {
                text += rest[a...]
                rest = ""
            }
        }
        text += rest
        var out = format(text)
        for (i, c) in codes.enumerated() { out = out.replacingOccurrences(of: "\u{E000}\(i)\u{E001}", with: c) }
        return out
    }

    private static let rules: [(NSRegularExpression, String)] = [
        (#"!\[\[([^\]|]+)(?:\|[^\]]*)?\]\]"#, "<img src=\"$1\" alt=\"$1\">"),
        (#"!\[([^\]]*)\]\(([^)\s]+)(?:\s+&quot;[^)]*&quot;)?\)"#, "<img src=\"$2\" alt=\"$1\">"),
        (#"\[\[([^\]|]+)\|([^\]]+)\]\]"#, "<span class=\"wl\">$2</span>"),
        (#"\[\[([^\]]+)\]\]"#, "<span class=\"wl\">$1</span>"),
        (#"\[([^\]]+)\]\(([^)\s]+)(?:\s+&quot;[^)]*&quot;)?\)"#, "<a href=\"$2\">$1</a>"),
        (#"&lt;(https?://[^\s&]+)&gt;"#, "<a href=\"$1\">$1</a>"),
        (#"(?<![\w"=/>])(https?://[^\s<)]+)"#, "<a href=\"$1\">$1</a>"),
        (#"\*\*(?=\S)(.+?)(?<=\S)\*\*"#, "<strong>$1</strong>"),
        (#"(?<!\w)__(?=\S)(.+?)(?<=\S)__(?!\w)"#, "<strong>$1</strong>"),
        (#"(?<![\*\w])\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?!\*)"#, "<em>$1</em>"),
        (#"(?<!\w)_(?=\S)(.+?)(?<=\S)_(?!\w)"#, "<em>$1</em>"),
        (#"~~(.+?)~~"#, "<del>$1</del>"),
        (#"==(.+?)=="#, "<mark>$1</mark>"),
        (#"\n"#, "<br>\n"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    private static func format(_ s: String) -> String {
        var t = esc(s)
        for (re, tpl) in rules {
            t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: tpl)
        }
        return t
    }
}
