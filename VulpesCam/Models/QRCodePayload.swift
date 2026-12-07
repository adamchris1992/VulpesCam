import Foundation

/// Parsed representation of a scanned QR code payload.
public struct QRCodePayload: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case url(URL)
        case wifi(ssid: String, security: String?, password: String?, isHidden: Bool)
        case text(String)
    }

    public let id: String
    public let rawString: String
    public let kind: Kind

    public init(rawString: String) {
        self.id = rawString
        self.rawString = rawString
        self.kind = Self.parse(rawString)
    }

    public var displayTitle: String {
        switch kind {
        case .url(let url):
            if let host = url.host, !host.isEmpty {
                let path = url.path
                if path.isEmpty || path == "/" {
                    return host
                }
                return "\(host)\(path)"
            }
            return url.absoluteString
        case .wifi(let ssid, _, _, _):
            return "Wi-Fi: \(ssid)"
        case .text(let text):
            let collapsed = text
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return collapsed.isEmpty ? "QR Code" : collapsed
        }
    }

    public var subtitle: String {
        switch kind {
        case .url(let url):
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "http" || scheme == "https" {
                return "Open in Safari"
            }
            return "Open Link"
        case .wifi(_, let security, let password, _):
            if let password, !password.isEmpty {
                let sec = (security?.isEmpty == false) ? security! : "WPA"
                return "Copy Password · \(sec)"
            }
            return "Copy Network Name"
        case .text:
            return "Copy Text"
        }
    }

    public var systemImageName: String {
        switch kind {
        case .url(let url):
            let scheme = url.scheme?.lowercased() ?? ""
            return (scheme == "http" || scheme == "https") ? "safari" : "link"
        case .wifi:
            return "wifi"
        case .text:
            return "doc.on.doc"
        }
    }

    public var actionURL: URL? {
        if case .url(let url) = kind {
            return url
        }
        return nil
    }

    public var copyableText: String {
        switch kind {
        case .url(let url):
            return url.absoluteString
        case .wifi(let ssid, _, let password, _):
            if let password, !password.isEmpty {
                return password
            }
            return ssid
        case .text(let text):
            return text
        }
    }

    // MARK: - Parsing

    private static func parse(_ raw: String) -> Kind {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.uppercased().hasPrefix("WIFI:"),
           let wifi = parseWiFi(trimmed) {
            return wifi
        }

        if let url = parseURL(trimmed) {
            return .url(url)
        }

        return .text(trimmed)
    }

    private static func parseURL(_ string: String) -> URL? {
        guard !string.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return nil
        }
        guard let url = URL(string: string),
              let scheme = url.scheme?.lowercased(),
              !scheme.isEmpty else {
            return nil
        }

        switch scheme {
        case "http", "https":
            guard let host = url.host, !host.isEmpty else { return nil }
            return url
        case "tel", "mailto", "sms", "facetime", "facetime-audio":
            return url
        default:
            return nil
        }
    }

    /// Parses standard `WIFI:T:<auth>;S:<ssid>;P:<password>;H:<hidden>;;` QR payloads,
    /// handling escaped `\;`, `\:`, `\\`, and `\,` sequences.
    private static func parseWiFi(_ string: String) -> Kind? {
        let body = String(string.dropFirst("WIFI:".count))
        var fields: [String: String] = [:]
        var current = ""
        var escaping = false

        for ch in body {
            if escaping {
                current.append(ch)
                escaping = false
                continue
            }
            if ch == "\\" {
                escaping = true
                continue
            }
            if ch == ";" {
                if let colonIdx = current.firstIndex(of: ":") {
                    let key = String(current[..<colonIdx]).uppercased()
                    let value = String(current[current.index(after: colonIdx)...])
                    fields[key] = value
                }
                current = ""
            } else {
                current.append(ch)
            }
        }

        if let colonIdx = current.firstIndex(of: ":") {
            let key = String(current[..<colonIdx]).uppercased()
            let value = String(current[current.index(after: colonIdx)...])
            fields[key] = value
        }

        guard let ssid = fields["S"], !ssid.isEmpty else {
            return nil
        }
        let security = fields["T"]
        let password = fields["P"]
        let isHidden = fields["H"]?.lowercased() == "true"
        return .wifi(ssid: ssid, security: security, password: password, isHidden: isHidden)
    }
}
