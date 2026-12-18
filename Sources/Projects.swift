import Foundation

/// 見るフォルダ直下の 1 プロジェクト（<notesDir>/projects/README.md の 1 行）
struct Project {
    let folder: String   // 見るフォルダ直下のフォルダ名
    let note: URL?       // <notesDir>/projects/<名前>.md
    let desc: String     // 一覧の 1 行の説明（短く）
}

enum Projects {
    /// README の行からフォルダがある物だけ。README が無い時は直下のフォルダ全部
    /// プロジェクトの一覧（projects/README.md）があるか。無ければ、見るフォルダそのものを 1 つのプロジェクトとして扱う
    static func hasList(root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("\(Places.notesDir)/projects/README.md").path)
    }

    static func load(root: URL) -> (list: [Project], others: [String]) {
        let fm = FileManager.default
        let top = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && !Skip.dir($0) }
            .map { $0.lastPathComponent.nfc }
        guard let text = try? String(contentsOf: root.appendingPathComponent("\(Places.notesDir)/projects/README.md"), encoding: .utf8) else {
            return (top.sorted().map { Project(folder: $0, note: nil, desc: "") }, [])
        }
        var list: [Project] = []
        for line in text.components(separatedBy: "\n") where line.hasPrefix("- ") {
            // 「- [[projects/x|x]] — `x/` — 説明」
            let parts = line.components(separatedBy: " — ")
            guard parts.count >= 3, let folder = folderName(parts[1]), top.contains(folder),
                  !list.contains(where: { $0.folder == folder }) else { continue }
            var note: URL?
            if let r = parts[0].range(of: "[[projects/"),
               let end = parts[0][r.upperBound...].firstIndex(where: { $0 == "|" || $0 == "]" }) {
                let noteName = String(parts[0][r.upperBound..<end])
                let u = root.appendingPathComponent("\(Places.notesDir)/projects/\(noteName).md")
                // .. でノートのフォルダの外を指す物は読まない
                if !noteName.split(separator: "/").contains(".."), fm.fileExists(atPath: u.path) { note = u }
            }
            list.append(Project(folder: folder, note: note, desc: shortDesc(parts[2])))
        }
        // 書き方が変わって 1 つも拾えない時は、直下のフォルダ全部をプロジェクトとして出す（空にしない）
        if list.isEmpty { return (top.sorted().map { Project(folder: $0, note: nil, desc: "") }, []) }
        let known = Set(list.map(\.folder))
        return (list, top.filter { !known.contains($0) }.sorted())
    }

    private static func folderName(_ s: String) -> String? {
        guard let a = s.firstIndex(of: "`"), let b = s[s.index(after: a)...].firstIndex(of: "`") else { return nil }
        var f = String(s[s.index(after: a)..<b])
        if f.hasSuffix("/") { f.removeLast() }
        return f.isEmpty || f.contains("/") ? nil : f.nfc
    }

    private static func shortDesc(_ s: String) -> String {
        var t = s
        if let i = t.firstIndex(where: { "（(。".contains($0) }) { t = String(t[..<i]) }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.count > 22 ? String(t.prefix(22)) + "…" : t
    }

    /// 「2026-11-08-myapp-list-rows」→ myapp（一番長く当たる名前。myapp と myapp-desk を取り違えない）
    static func owner(slugOf file: String, names: [String]) -> String? {
        var slug = (file as NSString).deletingPathExtension
        if slug.count > 11, slug.prefix(10).allSatisfy({ $0.isNumber || $0 == "-" }) { slug = String(slug.dropFirst(11)) }
        return names.filter { slug == $0 || slug.hasPrefix($0 + "-") }.max { $0.count < $1.count }
    }
}

/// ファイルの見出し（HTML の <title>・Markdown の最初の # 行・frontmatter の project）。日時が同じ間は覚えておく
enum Heads {
    struct Head { let title: String?; let project: String? }
    private static var cache: [String: (Date, Head)] = [:]

    static func of(_ e: FileEntry) -> Head {
        if let c = cache[e.rel], c.0 == e.mtime { return c.1 }
        var title: String?, project: String?
        let fh = try? FileHandle(forReadingFrom: e.url)
        defer { try? fh?.close() }
        if let d = try? fh?.read(upToCount: 8192) {
            let s = String(decoding: d, as: UTF8.self)
            if e.key.hasSuffix(".html") || e.key.hasSuffix(".htm") {
                if let a = s.range(of: "<title>", options: .caseInsensitive),
                   let b = s.range(of: "</title>", options: .caseInsensitive, range: a.upperBound..<s.endIndex) {
                    title = String(s[a.upperBound..<b.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else {
                var inFront = false
                for (i, line) in s.components(separatedBy: "\n").enumerated() {
                    if i == 0 && line == "---" { inFront = true; continue }
                    if inFront {
                        if line == "---" { inFront = false } else if line.hasPrefix("project:") {
                            project = normalizeProject(String(line.dropFirst(8)))
                        }
                        continue
                    }
                    if line.hasPrefix("# ") { title = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces); break }
                }
            }
        }
        let h = Head(title: (title?.isEmpty ?? true) ? nil : title, project: project)
        cache[e.rel] = (e.mtime, h)
        return h
    }

    /// 「myapp」「"[[projects/myapp]]"」「[[projects/myapp|myapp]]」→ myapp
    static func normalizeProject(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if s.hasPrefix("[[") { s = String(s.dropFirst(2)) }
        if s.hasSuffix("]]") { s = String(s.dropLast(2)) }
        if let bar = s.firstIndex(of: "|") { s = String(s[..<bar]) }
        if s.hasPrefix("projects/") { s = String(s.dropFirst(9)) }
        s = s.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }
}

struct MaterialItem {
    let title: String
    let sub: String
    let url: URL
    let date: Date?      // 月の小見出しに使う（ノートなどは nil）
    let external: Bool   // claude.ai などブラウザで開く物
}

struct MaterialSection {
    let key: String
    let title: String
    let items: [MaterialItem]
}

/// 「資料」の中身: そのプロジェクトのノート・決めたこと・調べたこと・図や見本・PDF・公開した物（この順で左に並ぶ）
enum Materials {
    /// 概要で上から並べる順（見たい物が先）
    static let overviewOrder = ["favorites", "decisions", "figures", "research", "notes", "pdfs", "published"]

    static func build(project p: Project, all names: [String], index: FileIndex) -> [MaterialSection] {
        let whole = p.folder.isEmpty   // 見るフォルダそのもの（プロジェクトの一覧が無い時）
        let prefix = whole ? "" : p.folder.lowercased() + "/"
        let name = whole ? index.root.lastPathComponent : p.folder
        let notesDir = Places.notesDir
        func owned(_ e: FileEntry, under dir: String) -> Bool {
            guard e.key.hasPrefix(dir), !e.rel.dropFirst(dir.count).contains("/") else { return false }
            if let proj = Heads.of(e).project { return proj == p.folder }
            return Projects.owner(slugOf: e.name, names: names) == p.folder
        }
        func place(_ e: FileEntry) -> String {
            let d = !whole && e.dir.hasPrefix(p.folder + "/") ? String(e.dir.dropFirst(p.folder.count + 1)) : e.dir
            return (d.isEmpty ? name : d) + " · " + Fmt.when(e.mtime)
        }
        func title(_ e: FileEntry) -> String {
            var t = Heads.of(e).title ?? (e.name as NSString).deletingPathExtension
            // 「myapp: 〜」の頭は選んでいるプロジェクトと同じなので省く
            for sep in [": ", "：", " — "] where t.hasPrefix(name + sep) { t = String(t.dropFirst(name.count + sep.count)) }
            return t
        }
        /// 名前の頭の日付（2026-11-08-…）。無ければ更新日時
        func dated(_ e: FileEntry) -> Date {
            dayParser.date(from: String(e.name.prefix(10))) ?? e.mtime
        }
        let entries = index.recent   // 新しい順
        var out: [MaterialSection] = []

        // ノート
        var notes: [MaterialItem] = []
        if let n = p.note {
            let when = (try? n.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { " · 更新 " + Fmt.when($0) } ?? ""
            notes.append(MaterialItem(title: "\(p.folder) の今の状態", sub: "\(notesDir)/projects/\(n.lastPathComponent)" + when, url: n, date: nil, external: false))
        }
        let base = whole ? index.root : index.root.appendingPathComponent(p.folder)
        for f in Places.guideFiles where FileManager.default.fileExists(atPath: base.appendingPathComponent(f).path) {
            notes.append(MaterialItem(title: f, sub: "\(name)/\(f)", url: base.appendingPathComponent(f), date: nil, external: false))
        }
        if !notes.isEmpty { out.append(MaterialSection(key: "notes", title: "ノート", items: notes)) }

        // 決めたこと・調べたこと（vault の直下・名前の日付の新しい順）
        for (key, label, dir) in [("decisions", "決めたこと", notesDir.lowercased() + "/decisions/"), ("research", "調べたこと", notesDir.lowercased() + "/research/")] {
            let items = entries.filter { owned($0, under: dir) && ($0.key.hasSuffix(".md") || $0.key.hasSuffix(".html")) }
                .map { (e: $0, d: dated($0)) }
                .sorted { $0.d != $1.d ? $0.d > $1.d : $0.e.name > $1.e.name }
                .map { MaterialItem(title: title($0.e), sub: Fmt.dayShort($0.d) + " · " + $0.e.name, url: $0.e.url, date: $0.d, external: false) }
            if !items.isEmpty { out.append(MaterialSection(key: key, title: label, items: items)) }
        }

        // 図・見本（既定は *.artifact.html・更新の新しい順）
        let sufs = Places.figureSuffixes
        let figs = entries.filter { e in e.key.hasPrefix(prefix) && sufs.contains { e.key.hasSuffix($0) } }
            .map { MaterialItem(title: title($0), sub: place($0), url: $0.url, date: $0.mtime, external: false) }
        if !figs.isEmpty { out.append(MaterialSection(key: "figures", title: "図・見本", items: figs)) }

        // 手順書・PDF（同じ名前が別の場所にもある時は写しとみなし、新しい 1 つだけ）
        // latest というフォルダがあれば、そこが配る版なのでそれだけ出す（元の PDF と二重に並ばないように）
        var seen = Set<String>()
        let allPdfs = entries.filter { $0.key.hasPrefix(prefix) && $0.key.hasSuffix(".pdf") }
        let latest = allPdfs.filter { $0.dir == "latest" || $0.dir.hasSuffix("/latest") }
        let pdfs = (latest.isEmpty ? allPdfs : latest).filter { seen.insert($0.name).inserted }
            .map { MaterialItem(title: $0.name, sub: place($0), url: $0.url, date: $0.mtime, external: false) }
        if !pdfs.isEmpty { out.append(MaterialSection(key: "pdfs", title: "手順書・PDF", items: pdfs)) }

        // 公開した物（ノートの「索引:」の URL）
        if let n = p.note, let text = try? String(contentsOf: n, encoding: .utf8),
           let line = text.components(separatedBy: "\n").first(where: { $0.hasPrefix("- 索引") }),
           let r = line.range(of: #"https://claude\.ai/[A-Za-z0-9/_-]+"#, options: .regularExpression),
           let url = URL(string: String(line[r])) {
            out.append(MaterialSection(key: "published", title: "公開した物", items: [
                MaterialItem(title: "アーティファクトの索引 ↗", sub: "claude.ai で開く（ブラウザ・ログインが要る）", url: url, date: nil, external: true),
            ]))
        }

        // お気に入り（図・見本と PDF から）。左のいちばん上に置く
        let favs = (figs + pdfs).filter { Marks.shared.isFavorite($0.url) }
        if !favs.isEmpty { out.insert(MaterialSection(key: "favorites", title: "★ お気に入り", items: favs), at: 0) }
        return out
    }

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
