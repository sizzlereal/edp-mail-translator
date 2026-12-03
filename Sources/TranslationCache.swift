import Foundation
import CryptoKit

/// Translations saved on disk (~/Library/Application Support/Mail Translator/Translations),
/// so re-opening an email never uses DeepL credits again, even after a restart.
/// Entries unused for 90 days are deleted.
final class TranslationCache {
    struct Entry: Codable {
        let subject: String
        let html: String
        let language: String
    }

    private var memory: [String: Entry] = [:]
    private let dir: URL
    private static let maxAge: TimeInterval = 90 * 24 * 3600

    init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Mail Translator/Translations")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        DispatchQueue.global(qos: .background).async { [dir] in TranslationCache.prune(dir) }
    }

    private func file(for key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(hash + ".json")
    }

    subscript(key: String) -> Entry? {
        get {
            if let e = memory[key] { return e }
            let url = file(for: key)
            guard let data = try? Data(contentsOf: url),
                  let e = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            if memory.count > 500 { memory.removeAll() }
            memory[key] = e
            return e
        }
        set {
            guard let e = newValue else { return }
            if memory.count > 500 { memory.removeAll() }
            memory[key] = e
            if let data = try? JSONEncoder().encode(e) {
                FileManager.default.createFile(atPath: file(for: key).path, contents: data,
                                               attributes: [.posixPermissions: 0o600])
            }
        }
    }

    /// Number of saved translations and their size on disk.
    func stats() -> (count: Int, bytes: Int) {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return (files.count, bytes)
    }

    /// Deletes every saved translation. Returns how many were removed.
    @discardableResult
    func clear() -> Int {
        memory.removeAll()
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var n = 0
        for f in files where (try? fm.removeItem(at: f)) != nil { n += 1 }
        return n
    }

    private static func prune(_ dir: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        let cutoff = Date().addingTimeInterval(-maxAge)
        for f in files {
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, date < cutoff { try? fm.removeItem(at: f) }
        }
    }
}
