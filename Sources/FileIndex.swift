import Foundation
import CoreServices

/// 1 ファイル。文字列は相対パスと検索用の 2 本だけ持ち、名前などはその場で切り出す（数万件でも軽く）
struct FileEntry {
    let root: String   // 見るフォルダの絶対パス（全件で共有）
    let rel: String    // 見るフォルダからの相対（NFC）
    let key: String    // 検索用（rel の小文字）
    let mtime: Date
    let size: Int

    var path: String { root + "/" + rel }
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { String(rel[FileEntry.tail(rel)...]) }
    var dir: String {
        let t = FileEntry.tail(rel)
        return t == rel.startIndex ? "" : String(rel[..<rel.index(before: t)])
    }
    var nameKey: Substring { key[FileEntry.tail(key)...] }
    static func tail(_ s: String) -> String.Index { s.lastIndex(of: "/").map { s.index(after: $0) } ?? s.startIndex }
}

/// 一覧と検索に入れないもの
enum Skip {
    static let names: Set<String> = ["node_modules", "DerivedData", "venv", "__pycache__", "Pods"]
    /// 隠しフォルダは基本入れない（Finder と同じ）。AI エージェントの設定と GitHub のフォルダだけ見る
    static let hiddenAllowed: Set<String> = [".claude", ".codex", ".cursor", ".gemini", ".agents", ".windsurf", ".github", ".skills"]
    /// 中身を持つ「1 個のファイル」として扱うフォルダ
    static let packages: Set<String> = ["app", "framework", "bundle", "xcarchive", "photoslibrary", "appex", "plugin", "kext"]

    static func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        return packages.contains(name[name.index(after: dot)...].lowercased())
    }

    static func dirName(_ name: String) -> Bool {
        if name.hasPrefix(".") { return !hiddenAllowed.contains(name) }
        return names.contains(name) || isPackage(name)
    }

    static func dir(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if dirName(name) { return true }
        let parent = url.deletingLastPathComponent()
        if name == "worktrees" && parent.lastPathComponent == ".claude" { return true }
        if name == "target" && FileManager.default.fileExists(atPath: parent.appendingPathComponent("Cargo.toml").path) { return true }
        return false
    }

    static func file(_ name: String) -> Bool {
        name == ".DS_Store" || name == "Icon\r" || name.hasSuffix(".swp")
    }

    /// 「最近」と ⌘P には入れない最上段のフォルダ（フォルダの木では見られる）。
    /// 既定は無し。入れる時は `defaults write io.github.eelcat.peek indexExclude -array <フォルダ名> ...`
    static var indexExclude: Set<String> = Set(defaults.stringArray(forKey: "indexExclude") ?? [])

    static func excludedFromIndex(_ rel: String) -> Bool {
        guard let first = rel.split(separator: "/", maxSplits: 1).first else { return false }
        return indexExclude.contains(String(first))
    }

    /// FSEvents の相対パスが除外のフォルダの中か（最後の要素は除く）
    static func rel(_ rel: String, root: String) -> Bool {
        let comps = rel.split(separator: "/").map(String.init)
        for (i, s) in comps.dropLast().enumerated() {
            if dirName(s) { return true }
            // 最初に読む時（dir）と同じく、Rust の target だけ除く
            if s == "target" && FileManager.default.fileExists(atPath: ([root] + comps[..<i] + ["Cargo.toml"]).joined(separator: "/")) { return true }
            if s == "worktrees" && i > 0 && comps[i - 1] == ".claude" { return true }
        }
        return false
    }
}

/// 見るフォルダの中のファイルを覚えておき、変化（FSEvents）で差分だけ直す。常駐はしない（アプリが開いている間だけ）。
final class FileIndex {
    private(set) var root: URL
    private(set) var rootPath: String
    /// 新しい順（main だけで触る）
    private(set) var recent: [FileEntry] = []
    /// 変わったフォルダの絶対パス（nil = 全部読み直した）
    var onChange: ((Set<String>?) -> Void)?

    private var byRel: [String: FileEntry] = [:]   // queue の上だけで触る
    private let queue = DispatchQueue(label: "peek.index", qos: .userInitiated)
    private let searchQueue = DispatchQueue(label: "peek.search", qos: .userInteractive)
    private var stream: FSEventStreamRef?
    private var lastFull = Date.distantPast
    private var searchGen = 0
    private static let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]

    init(root: URL) {
        self.root = root.realFileURL
        rootPath = self.root.path
    }

    func start() {
        // 見張りを先に始める（読み終わるまでの間の変化を取りこぼさない）
        watch()
        fullScan()
    }

    func setRoot(_ url: URL) {
        stopWatching()
        root = url.realFileURL
        rootPath = root.path
        start()
    }

    func rescanIfStale() {
        if Date().timeIntervalSince(lastFull) > 600 { fullScan() }
    }

    /// 見るフォルダの中なら相対パス（NFC）
    func relOf(_ path: String) -> String? {
        let p = path.nfc, r = rootPath.nfc
        return p.hasPrefix(r + "/") ? String(p.dropFirst(r.count + 1)) : nil
    }

    func fullScan() {
        lastFull = Date()
        let root = self.root, rootPath = self.rootPath
        queue.async {
            var map: [String: FileEntry] = [:]
            map.reserveCapacity(30_000)
            FileIndex.walk(root, rootPath: rootPath) { map[$0.rel] = $0 }
            self.byRel = map
            self.publish(nil)
        }
    }

    private func publish(_ dirs: Set<String>?) {
        let sorted = byRel.values.sorted { $0.mtime > $1.mtime }
        DispatchQueue.main.async {
            self.recent = sorted
            self.onChange?(dirs)
        }
    }

    static func walk(_ start: URL, rootPath: String, _ add: (FileEntry) -> Void) {
        guard let en = FileManager.default.enumerator(at: start, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
                                                      errorHandler: { _, _ in true }) else { return }
        var done = false
        while !done {
            // 1 件ごとに片付ける（数万件の一時オブジェクトを溜めない）
            autoreleasepool {
                guard let url = en.nextObject() as? URL else { done = true; return }
                guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return }
                if v.isDirectory == true {
                    if Skip.dir(url) || (url.deletingLastPathComponent().path == rootPath && Skip.indexExclude.contains(url.lastPathComponent)) {
                        en.skipDescendants()
                    }
                    return
                }
                if let e = entry(url, rootPath: rootPath, values: v) { add(e) }
            }
        }
    }

    static func entry(_ url: URL, rootPath: String, values v: URLResourceValues) -> FileEntry? {
        if Skip.file(url.lastPathComponent) { return nil }
        let path = url.path
        guard path.hasPrefix(rootPath + "/") else { return nil }
        let rel = String(path.dropFirst(rootPath.count + 1)).nfc
        return FileEntry(root: rootPath, rel: rel, key: rel.lowercased(),
                         mtime: v.contentModificationDate ?? .distantPast, size: v.fileSize ?? 0)
    }

    // MARK: - FSEvents

    private func watch() {
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, count, pathsPtr, flagsPtr, _ in
            guard let info else { return }
            let me = Unmanaged<FileIndex>.fromOpaque(info).takeUnretainedValue()
            let arr = Unmanaged<CFArray>.fromOpaque(pathsPtr).takeUnretainedValue() as NSArray
            var events: [(String, UInt32)] = []
            events.reserveCapacity(count)
            for i in 0..<count {
                if let p = arr[i] as? String { events.append((p, flagsPtr[i])) }
            }
            me.receive(events)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, cb, &ctx, [rootPath] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    private func stopWatching() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    /// queue の上で呼ばれる
    private func receive(_ events: [(String, UInt32)]) {
        let rescan = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
            | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
        var dirs = Set<String>()
        var full = false
        for (p, f) in events {
            let flags = Int(f)
            if flags & rescan != 0 { full = true; continue }
            guard let rel = relOf(p), !Skip.rel(rel, root: rootPath), !Skip.excludedFromIndex(rel) else { continue }
            let url = URL(fileURLWithPath: p)
            // 除外のフォルダ自身の変化（.state など）は数えない（一覧を作り直す無駄を出さない）
            if flags & kFSEventStreamEventFlagItemIsDir != 0 && Skip.dir(url) { continue }
            dirs.insert(url.deletingLastPathComponent().path)
            if let v = try? url.resourceValues(forKeys: Set(FileIndex.keys)) {
                if v.isDirectory == true {
                    if Skip.dir(url) { continue }
                    // 新しくできた・名前が変わったフォルダは中身ごと読む
                    let rp = rootPath
                    FileIndex.walk(url, rootPath: rp) { byRel[$0.rel] = $0 }
                    dirs.insert(p)
                } else if let e = FileIndex.entry(url, rootPath: rootPath, values: v) {
                    byRel[e.rel] = e
                }
            } else {
                byRel[rel] = nil
                if flags & kFSEventStreamEventFlagItemIsDir != 0 {
                    let prefix = rel + "/"
                    byRel = byRel.filter { !$0.key.hasPrefix(prefix) }
                    dirs.insert(p)
                }
            }
        }
        if full {
            lastFull = Date()
            var map: [String: FileEntry] = [:]
            FileIndex.walk(root, rootPath: rootPath) { map[$0.rel] = $0 }
            byRel = map
            publish(nil)
        } else if !dirs.isEmpty {
            publish(dirs)
        }
    }

    // MARK: - 検索

    /// 文字が順に含まれていれば当たる。空白で区切った語はすべて当たる必要がある。boost は相対パス → 加点
    /// within: そのプロジェクト（見るフォルダ直下のフォルダ名）の中だけ
    func search(_ query: String, boost: [String: Int], within: String? = nil, limit: Int = 60, done: @escaping ([FileEntry]) -> Void) {
        searchGen += 1
        let gen = searchGen
        let all = recent
        let prefix = within.map { $0.lowercased() + "/" }
        let tokens = query.nfc.lowercased().split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
        searchQueue.async {
            let items = prefix.map { p in all.filter { $0.key.hasPrefix(p) } } ?? all
            let res = FileIndex.rank(items, tokens, boost, limit)
            DispatchQueue.main.async {
                if gen == self.searchGen { done(res) }
            }
        }
    }

    static func rank(_ items: [FileEntry], _ tokens: [String], _ boost: [String: Int], _ limit: Int) -> [FileEntry] {
        if tokens.isEmpty { return Array(items.prefix(limit)) }
        let now = Date()
        var hits: [(score: Int, order: Int, entry: FileEntry)] = []
        for (i, e) in items.enumerated() {
            let nk = e.nameKey
            var total = 0
            var ok = true
            for t in tokens {
                guard let s = score(t, nk, e.key) else { ok = false; break }
                total += s
            }
            guard ok else { continue }
            let age = now.timeIntervalSince(e.mtime)
            if age < 86_400 { total += 60 } else if age < 7 * 86_400 { total += 30 }
            total += boost[e.rel] ?? 0
            hits.append((total, i, e))
        }
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        return hits.prefix(limit).map { $0.entry }
    }

    private static func score(_ t: String, _ name: Substring, _ key: String) -> Int? {
        let shortBonus = max(0, 40 - name.count)
        if name == t { return 1000 }
        if name.hasPrefix(t) { return 800 + shortBonus }
        if name.contains(t) { return 600 + shortBonus }
        if key.contains(t) { return 400 }
        if subsequence(t, name) { return 300 + shortBonus }
        if subsequence(t, key[...]) { return 100 }
        return nil
    }

    private static func subsequence(_ t: String, _ s: Substring) -> Bool {
        var it = s.unicodeScalars.makeIterator()
        outer: for c in t.unicodeScalars {
            while let x = it.next() {
                if x == c { continue outer }
            }
            return false
        }
        return true
    }
}
