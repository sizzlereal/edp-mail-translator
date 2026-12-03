import Foundation

/// Minimal MIME reader: pulls the text/html part out of a raw email source.
enum MIME {
    static func html(fromSource raw: String) -> String? {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        return findHTML(normalized, depth: 0)
    }

    private static func findHTML(_ entity: String, depth: Int) -> String? {
        guard depth < 8 else { return nil }
        let (headers, body) = split(entity)
        let ctype = headers["content-type"] ?? "text/plain"
        let mediaType = ctype.split(separator: ";").first.map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
        } ?? ""

        if mediaType.hasPrefix("multipart/") {
            guard let boundary = param("boundary", in: ctype) else { return nil }
            for part in parts(of: body, boundary: boundary) {
                if let html = findHTML(part, depth: depth + 1) { return html }
            }
            return nil
        }
        guard mediaType == "text/html" else { return nil }
        let encoding = (headers["content-transfer-encoding"] ?? "").lowercased()
        let charset = param("charset", in: ctype) ?? "utf-8"
        return decode(body, transferEncoding: encoding, charset: charset)
    }

    private static func split(_ entity: String) -> ([String: String], String) {
        let headerText: Substring
        let body: String
        if let r = entity.range(of: "\n\n") {
            headerText = entity[..<r.lowerBound]
            body = String(entity[r.upperBound...])
        } else {
            headerText = Substring(entity)
            body = ""
        }
        var headers: [String: String] = [:]
        var lastKey: String?
        for line in headerText.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = line.first, first == " " || first == "\t", let k = lastKey {
                headers[k, default: ""] += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].lowercased().trimmingCharacters(in: .whitespaces)
                headers[k] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                lastKey = k
            }
        }
        return (headers, body)
    }

    private static func param(_ name: String, in header: String) -> String? {
        for piece in header.split(separator: ";").dropFirst() {
            let kv = piece.split(separator: "=", maxSplits: 1)
            guard kv.count == 2,
                  kv[0].trimmingCharacters(in: .whitespaces).lowercased() == name else { continue }
            return kv[1].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return nil
    }

    private static func parts(of body: String, boundary: String) -> [String] {
        let delimiter = "--" + boundary
        var result: [String] = []
        var current: [Substring]?
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == delimiter + "--" {
                if let c = current { result.append(c.joined(separator: "\n")) }
                current = nil
                break
            } else if trimmed == delimiter {
                if let c = current { result.append(c.joined(separator: "\n")) }
                current = []
            } else {
                current?.append(line)
            }
        }
        if let c = current { result.append(c.joined(separator: "\n")) }
        return result
    }

    private static func decode(_ body: String, transferEncoding: String, charset: String) -> String? {
        let data: Data
        switch transferEncoding {
        case "base64":
            guard let d = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else { return nil }
            data = d
        case "quoted-printable":
            data = quotedPrintable(body)
        default:
            return body   // 7bit/8bit: Mail has already turned it into text
        }
        let cfEnc = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        if cfEnc != kCFStringEncodingInvalidId {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEnc))
            if let s = String(data: data, encoding: enc) { return s }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func quotedPrintable(_ s: String) -> Data {
        let bytes = Array(s.utf8)
        var out = Data(capacity: bytes.count)
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 48...57: return b - 48
            case 65...70: return b - 55
            case 97...102: return b - 87
            default: return nil
            }
        }
        while i < bytes.count {
            let b = bytes[i]
            if b == 61 /* = */ {
                if i + 1 < bytes.count, bytes[i + 1] == 10 { i += 2; continue }        // soft break
                if i + 2 < bytes.count, let h = hex(bytes[i + 1]), let l = hex(bytes[i + 2]) {
                    out.append(h << 4 | l); i += 3; continue
                }
            }
            out.append(b); i += 1
        }
        return out
    }
}

/// Turns email HTML / plain text into safe, compact HTML for the drawer.
enum HTMLPrep {
    private static func strip(_ html: String, _ pattern: String, with replacement: String = "") -> String {
        guard let re = try? NSRegularExpression(pattern: pattern,
                                                options: [.caseInsensitive, .dotMatchesLineSeparators])
        else { return html }
        return re.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html),
                                           withTemplate: replacement)
    }

    /// Keep the body, drop scripts/styles/images/comments and inline colours so it fits the drawer.
    static func clean(_ html: String) -> String {
        var h = html
        if let re = try? NSRegularExpression(pattern: "<body[^>]*>(.*)</body>",
                                             options: [.caseInsensitive, .dotMatchesLineSeparators]),
           let m = re.firstMatch(in: h, range: NSRange(h.startIndex..., in: h)),
           let r = Range(m.range(at: 1), in: h) {
            h = String(h[r])
        }
        h = strip(h, "<!--.*?-->")
        h = strip(h, "<(script|style|head|title|xml)[^>]*>.*?</\\1>")
        h = strip(h, "<(img|meta|link|base)\\b[^>]*>")
        h = strip(h, "\\s(style|class|bgcolor|color|background|face|width|height)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)")
        h = strip(h, "<font\\b[^>]*>")
        h = strip(h, "</font>")
        return h.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Plain text -> HTML with clickable URLs.
    static func fromPlainText(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = t as NSString
        var out = ""
        var last = 0
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for m in detector?.matches(in: t, range: NSRange(location: 0, length: ns.length)) ?? [] {
            guard let url = m.url else { continue }
            out += escape(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            out += "<a href=\"\(escape(url.absoluteString))\">\(escape(ns.substring(with: m.range)))</a>"
            last = m.range.location + m.range.length
        }
        out += escape(ns.substring(from: last))
        return out.replacingOccurrences(of: "\n", with: "<br>\n")
    }
}
