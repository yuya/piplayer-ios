import Foundation

/// 共有シート(拡張)→ 本体アプリへ動画を渡すための受け箱(App Group 共有領域)
enum Inbox {
    /// ⚠️ project.yml の App Group と同じ値にする
    static let appGroup = "group.com.example.piplayer"

    static var directory: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    /// 共有拡張側: 受け取った動画を受け箱へコピー(前回分は消す)
    @discardableResult
    static func store(_ source: URL) throws -> URL {
        guard let dir = directory else { throw CocoaError(.fileNoSuchFile) }
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(source.lastPathComponent)
        try fm.copyItem(at: source, to: dest)
        return dest
    }

    /// 本体アプリ側: 受け箱の動画を自分の領域へ移して返す(無ければ nil)
    static func consume() -> URL? {
        let fm = FileManager.default
        guard let dir = directory,
              let file = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first
        else { return nil }

        let current = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shared", isDirectory: true)
        try? fm.removeItem(at: current)
        try? fm.createDirectory(at: current, withIntermediateDirectories: true)
        let dest = current.appendingPathComponent(file.lastPathComponent)
        do {
            try fm.moveItem(at: file, to: dest)
            return dest
        } catch {
            try? fm.removeItem(at: file)
            return nil
        }
    }
}
