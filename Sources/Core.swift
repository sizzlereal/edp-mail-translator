import Cocoa
import NaturalLanguage
import Security

let mailBundleID = "com.apple.mail"

// MARK: - Settings

enum Settings {
    private static let d = UserDefaults.standard
    static var enabled: Bool {
        get { d.object(forKey: "enabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "enabled") }
    }
    /// Which side of Mail the drawer docks to: "right" or "left".
    static var side: String {
        get { d.string(forKey: "side") ?? "right" }
        set { d.set(newValue, forKey: "side") }
    }
    /// Shrink the Mail window to make room for the drawer (and restore it afterwards).
    static var resizeMail: Bool {
        get { d.object(forKey: "resizeMail") as? Bool ?? true }
        set { d.set(newValue, forKey: "resizeMail") }
    }
    /// DeepL target language: EN-US or EN-GB
    static var target: String {
        get { d.string(forKey: "target") ?? "EN-US" }
        set { d.set(newValue, forKey: "target") }
    }
}

// MARK: - DeepL key storage

/// Stored in ~/Library/Application Support/Mail Translator/deepl-key (readable only by you).
/// A file instead of the Keychain, so rebuilt versions of this unsigned app don't trigger
/// keychain password prompts. A key from an older version's Keychain item is moved over once.
enum Keychain {
    private static let service = "MailTranslator.DeepL"
    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Mail Translator/deepl-key")
    }

    static func get() -> String? {
        if let s = try? String(contentsOf: file, encoding: .utf8) {
            let k = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return k.isEmpty ? nil : k
        }
        // One-time migration from the Keychain.
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data, let key = String(data: data, encoding: .utf8) else { return nil }
        set(key)
        q.removeValue(forKey: kSecReturnData as String)
        q.removeValue(forKey: kSecMatchLimit as String)
        SecItemDelete(q as CFDictionary)
        return key
    }

    static func set(_ value: String?) {
        let fm = FileManager.default
        guard let value, !value.isEmpty else { try? fm.removeItem(at: file); return }
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        fm.createFile(atPath: file.path, contents: Data(value.utf8), attributes: [.posixPermissions: 0o600])
    }
}

// MARK: - Apple Mail bridge (AppleScript)

struct MailMessage {
    let messageID: String
    let sender: String
    let date: Date
    let size: Int
    let subject: String
    let body: String          // plain text from Mail
    let index: Int            // 1-based position in Mail's selection
}

enum MailError: Error {
    case notAuthorized
    case script(String)
}

/// Reads the selection from Apple Mail. A conversation counts as several selected messages.
final class MailBridge {
    static let maxSelection = 10
    private static let rs = "\u{1E}", us = "\u{1F}"

    private let idScript = NSAppleScript(source: """
    with timeout of 5 seconds
        tell application id "com.apple.mail"
            set s to selection
            set n to count of s
            if n is 0 or n > \(MailBridge.maxSelection) then return ""
            set out to ""
            repeat with m in s
                set out to out & (message id of m) & (character id 31)
            end repeat
            return out
        end tell
    end timeout
    """)!

    private let metaScript = NSAppleScript(source: """
    with timeout of 15 seconds
        tell application id "com.apple.mail"
            set s to selection
            set n to count of s
            if n is 0 or n > \(MailBridge.maxSelection) then return ""
            set us to character id 31
            set out to ""
            set nowDate to current date
            repeat with m in s
                set out to out & (message id of m) & us & (sender of m) & us & (((date received of m) - nowDate) as text) & us & ((message size of m) as text) & us & (subject of m) & us & (content of m) & (character id 30)
            end repeat
            return out
        end tell
    end timeout
    """)!

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: mailBundleID).isEmpty
    }

    private func exec(_ script: NSAppleScript) -> Result<String, MailError> {
        var err: NSDictionary?
        let out = script.executeAndReturnError(&err)
        if let err {
            let code = (err[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0
            if code == -1743 { return .failure(.notAuthorized) }
            return .failure(.script(err[NSAppleScript.errorMessage] as? String ?? "AppleScript error \(code)"))
        }
        return .success(out.stringValue ?? "")
    }

    /// Key identifying the current selection ("" when nothing usable is selected).
    func selectionKey() -> Result<String, MailError> { exec(idScript) }

    func selectedMessages() -> Result<[MailMessage], MailError> {
        let now = Date()
        return exec(metaScript).map { s in
            s.components(separatedBy: MailBridge.rs).enumerated().compactMap { i, rec in
                let f = rec.components(separatedBy: MailBridge.us)
                guard f.count >= 6 else { return nil }
                let offset = Double(f[2].replacingOccurrences(of: ",", with: ".")) ?? 0
                return MailMessage(messageID: f[0], sender: f[1], date: now.addingTimeInterval(offset),
                                   size: Int(f[3]) ?? 0, subject: f[4],
                                   body: f[5...].joined(separator: MailBridge.us), index: i + 1)
            }
        }
    }

    /// Raw RFC 822 source of one selected message (verified by Message-ID).
    func source(of msg: MailMessage) -> String? {
        let script = NSAppleScript(source: """
        with timeout of 15 seconds
            tell application id "com.apple.mail"
                set m to item \(msg.index) of (selection as list)
                return (message id of m) & (character id 31) & (source of m)
            end tell
        end timeout
        """)!
        guard case .success(let s) = exec(script),
              let r = s.range(of: MailBridge.us),
              s[..<r.lowerBound] == msg.messageID else { return nil }
        return String(s[r.upperBound...])
    }
}

// MARK: - Mail window position (no Accessibility permission needed)

enum MailWindow {
    static func screen(for frame: NSRect) -> NSScreen? {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
    }

    /// Moves/resizes Mail's front window (Cocoa coordinates). Uses the existing "control Mail" permission.
    @discardableResult
    static func setFrame(_ r: NSRect) -> Bool {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let l = Int(r.minX.rounded()), t = Int((primaryHeight - r.maxY).rounded())
        let rr = Int(r.maxX.rounded()), b = Int((primaryHeight - r.minY).rounded())
        let script = NSAppleScript(source: """
        with timeout of 5 seconds
            tell application id "com.apple.mail" to set bounds of front window to {\(l), \(t), \(rr), \(b)}
        end timeout
        """)
        var err: NSDictionary?
        script?.executeAndReturnError(&err)
        return err == nil
    }

    /// Frame (Cocoa coordinates) of Mail's front-most normal window.
    static func frontFrame() -> NSRect? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: mailBundleID).first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let pid = app.processIdentifier
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict),
                  r.width > 300, r.height > 200
            else { continue }
            return NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        }
        return nil
    }
}

// MARK: - Language detection (on-device)

struct Detection {
    let language: NLLanguage
    var name: String { languageName(language.rawValue) }
}

func languageName(_ code: String) -> String {
    Locale(identifier: "en").localizedString(forLanguageCode: code.lowercased()) ?? code.uppercased()
}

enum LanguageDetector {
    /// Returns the main non-English language if a meaningful share of the email isn't English.
    static func detect(subject: String, body: String) -> Detection? {
        let text = subject + "\n\n" + String(body.prefix(12000))

        // Group lines into chunks so short lines ("Dobrý den,") get enough context.
        var chunks: [String] = []
        var current = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if current.count >= 40 { chunks.append(current); current = "" }
                continue
            }
            current += (current.isEmpty ? "" : " ") + line
            if current.count >= 200 { chunks.append(current); current = "" }
        }
        if !current.isEmpty { chunks.append(current) }

        // Very short emails ("Díky, platí."): judge the whole text at once.
        if letterCount(text) < 40 {
            guard letterCount(text) >= 6, let lang = dominant(text), isForeign(lang) else { return nil }
            return Detection(language: lang)
        }

        // Weight each chunk by its ordinary (lowercase) words, so names, company
        // names and addresses in signatures count far less than real sentences.
        var counts: [NLLanguage: Int] = [:]
        var total = 0
        for chunk in chunks {
            guard letterCount(chunk) >= 12, let lang = dominant(chunk) else { continue }
            let weight = chunk.split(whereSeparator: { $0.isWhitespace })
                .filter { $0.first?.isLowercase == true }
                .reduce(0) { $0 + letterCount(String($1)) }
            counts[lang, default: 0] += weight
            total += weight
        }
        guard total > 0 else { return nil }
        let foreign = counts.filter { isForeign($0.key) }
        guard let top = foreign.max(by: { $0.value < $1.value }) else { return nil }
        let foreignTotal = foreign.values.reduce(0, +)
        guard Double(foreignTotal) / Double(total) >= 0.35, top.value >= 10 else { return nil }
        return Detection(language: top.key)
    }

    private static func isForeign(_ l: NLLanguage) -> Bool { l != .english && l != .undetermined }

    private static func letterCount(_ s: String) -> Int {
        s.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
    }

    private static func dominant(_ s: String) -> NLLanguage? {
        let r = NLLanguageRecognizer()
        r.processString(s)
        guard let lang = r.dominantLanguage,
              (r.languageHypotheses(withMaximum: 1)[lang] ?? 0) >= 0.6 else { return nil }
        return lang
    }
}

// MARK: - DeepL

enum DeepLError: LocalizedError {
    case badKey, quota, rateLimited, http(Int, String), network(String)
    var errorDescription: String? {
        switch self {
        case .badKey: return "DeepL rejected the API key. Check it via the menu bar icon → Set DeepL API Key…"
        case .quota: return "Your DeepL character quota for this month is used up."
        case .rateLimited: return "DeepL is rate-limiting requests. Try again in a moment."
        case .http(let c, let m): return "DeepL error \(c)\(m.isEmpty ? "" : ": \(m)")"
        case .network(let m): return "Network error: \(m)"
        }
    }
}

enum DeepL {
    private static func base(_ key: String) -> String {
        key.hasSuffix(":fx") ? "https://api-free.deepl.com" : "https://api.deepl.com"
    }

    private static func request(_ path: String, key: String, body: [String: Any]?) -> URLRequest {
        var r = URLRequest(url: URL(string: base(key) + path)!)
        r.timeoutInterval = 30
        r.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    private static func perform(_ r: URLRequest, _ done: @escaping (Result<[String: Any], DeepLError>) -> Void) {
        URLSession.shared.dataTask(with: r) { data, resp, err in
            let result: Result<[String: Any], DeepLError>
            if let err {
                result = .failure(.network(err.localizedDescription))
            } else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                switch code {
                case 200: result = .success(json)
                case 401, 403: result = .failure(.badKey)
                case 456: result = .failure(.quota)
                case 429: result = .failure(.rateLimited)
                default: result = .failure(.http(code, json["message"] as? String ?? ""))
                }
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }

    static func translate(_ texts: [String], key: String, target: String,
                          done: @escaping (Result<(texts: [String], source: String), DeepLError>) -> Void) {
        // HTML mode keeps links and formatting intact; only visible text is translated.
        let body: [String: Any] = ["text": texts, "target_lang": target, "tag_handling": "html"]
        perform(request("/v2/translate", key: key, body: body)) { r in
            done(r.flatMap { json in
                guard let arr = json["translations"] as? [[String: Any]], arr.count == texts.count else {
                    return .failure(.http(200, "Unexpected response"))
                }
                return .success((arr.map { $0["text"] as? String ?? "" },
                                 arr.first?["detected_source_language"] as? String ?? ""))
            })
        }
    }

    static func usage(key: String, done: @escaping (Result<(used: Int, limit: Int), DeepLError>) -> Void) {
        perform(request("/v2/usage", key: key, body: nil)) { r in
            done(r.map { (($0["character_count"] as? NSNumber)?.intValue ?? 0,
                          ($0["character_limit"] as? NSNumber)?.intValue ?? 0) })
        }
    }
}
