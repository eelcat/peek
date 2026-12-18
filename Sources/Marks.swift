import Foundation

/// お気に入りと分類（この Mac だけ・~/Library/Application Support/Peek/marks.json）。
/// 鍵は見るフォルダからの相対パスなので、ファイルの名前を変えると外れる。Claude がこの JSON を直して分け直すこともできる（窓に戻った時に読み直す）
final class Marks {
    static let shared = Marks()
    static let ungrouped = "未分類"

    private(set) var favorites = Set<String>()
    private(set) var groups: [String: String] = [:]
    /// 変わるたびに増える（一覧の作り直しの判定に使う）
    private(set) var revision = 0
    var rootPath = ""
    var onChange: (() -> Void)?

    private let file: URL
    private var loadedDate: Date?

    private struct Stored: Codable {
        var favorites: [String]
        var groups: [String: String]
    }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Peek", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("marks.json")
        load()
    }

    private func fileDate() -> Date? {
        try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// 読めた時だけ置き換える（手で直して壊れていても、覚えている分を消さない）
    @discardableResult
    private func load() -> Bool {
        loadedDate = fileDate()
        guard let d = try? Data(contentsOf: file) else { return false }
        guard let s = try? JSONDecoder().decode(Stored.self, from: d) else {
            // 壊れた物は次の保存で上書きしないよう、別の名前で残す
            let keep = file.deletingLastPathComponent().appendingPathComponent("marks.broken.json")
            try? FileManager.default.removeItem(at: keep)
            try? FileManager.default.copyItem(at: file, to: keep)
            return false
        }
        favorites = Set(s.favorites)
        groups = s.groups
        return true
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let d = try? enc.encode(Stored(favorites: favorites.sorted(), groups: groups)) {
            try? d.write(to: file, options: .atomic)
        }
        loadedDate = fileDate()
        changed()
    }

    private func changed() {
        revision += 1
        onChange?()
    }

    /// 外から JSON が直された時（窓に戻った時に見る）
    func reloadIfChanged() {
        guard fileDate() != loadedDate else { return }
        if load() { changed() }
    }

    private func key(_ url: URL) -> String {
        let p = url.path.nfc, r = rootPath.nfc + "/"
        return p.hasPrefix(r) ? String(p.dropFirst(r.count)) : p
    }

    func isFavorite(_ url: URL) -> Bool { favorites.contains(key(url)) }

    /// 変える前に読み直す（Claude が直した内容を、古い記憶で上書きしない）
    private func syncFromDisk() {
        if fileDate() != loadedDate { load() }
    }

    func toggleFavorite(_ url: URL) {
        syncFromDisk()
        let k = key(url)
        if favorites.contains(k) { favorites.remove(k) } else { favorites.insert(k) }
        save()
    }

    func group(_ url: URL) -> String { groups[key(url)] ?? Marks.ungrouped }

    /// nil で分類を外す
    func setGroup(_ url: URL, _ name: String?) {
        syncFromDisk()
        groups[key(url)] = name
        save()
    }

    /// このファイルと同じプロジェクトで使っている分類の名前
    func groupNames(near url: URL) -> [String] {
        let top = key(url).split(separator: "/").first.map { String($0) + "/" } ?? ""
        let names = Set(groups.filter { $0.key.hasPrefix(top) }.values)
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
