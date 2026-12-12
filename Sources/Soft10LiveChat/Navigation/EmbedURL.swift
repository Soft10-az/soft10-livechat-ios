import Foundation

/// Builds the mobile embed page URL: `{baseUrl}/widget/mobile?widget_id=...&lang=...&sdk=ios&sdk_version=...`.
enum EmbedURL {
    static let path = "/widget/mobile"

    static func make(baseURL: URL, widgetId: String, language: Soft10Language?, sdkVersion: String = SDKInfo.version) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        components.path = path
        components.fragment = nil
        var items = [URLQueryItem(name: "widget_id", value: widgetId)]
        if let language = language { items.append(URLQueryItem(name: "lang", value: language.rawValue)) }
        items.append(URLQueryItem(name: "sdk", value: SDKInfo.platform))
        items.append(URLQueryItem(name: "sdk_version", value: sdkVersion))
        components.queryItems = items
        return components.url
    }

    /// A widget id is `lc_` + 32 hex in production; the check only keeps URL-unsafe input out.
    static func isValidWidgetId(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 128 else { return false }
        return value.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90)
                || ($0.value >= 97 && $0.value <= 122) || $0 == "_" || $0 == "-"
        }
    }

    /// Accepts http(s) URLs with a host and nothing but an optional trailing slash as path.
    static func normalizedBaseURL(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.query = nil
        components.fragment = nil
        components.path = ""
        return components.url
    }
}

/// Same-origin test (scheme, host, port with default ports normalised).
enum OriginPolicy {
    static func port(of url: URL) -> Int? {
        if let port = url.port { return port }
        switch url.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }

    static func isSameOrigin(_ url: URL, as base: URL) -> Bool {
        sameOrigin(scheme: url.scheme, host: url.host, port: port(of: url), base: base)
    }

    static func sameOrigin(scheme: String?, host: String?, port: Int?, base: URL) -> Bool {
        guard let scheme = scheme?.lowercased(), let host = host?.lowercased(), !host.isEmpty else { return false }
        guard scheme == base.scheme?.lowercased(), host == base.host?.lowercased() else { return false }
        // A security origin reports port 0 for the default port.
        let normalised: Int? = (port == 0 || port == nil) ? (scheme == "https" ? 443 : 80) : port
        return normalised == self.port(of: base)
    }
}

/// What to do with a navigation request inside the chat WebView.
enum NavigationDecision: Equatable {
    case allow
    /// Cancel and hand the URL to the system (browser, mail, phone).
    case openExternally
    /// Cancel and drop it (`javascript:`, `file:`, `intent:`, custom schemes).
    case block
}

enum NavigationPolicy {
    /// The WebView may only show `baseURL + /widget/mobile`. Everything else leaves the WebView.
    static func decide(url: URL?, baseURL: URL) -> NavigationDecision {
        guard let url = url else { return .block }
        if OriginPolicy.isSameOrigin(url, as: baseURL), url.path == EmbedURL.path { return .allow }
        return ExternalURL.canOpen(url) ? .openExternally : .block
    }
}

/// Only these schemes are ever opened outside the app.
enum ExternalURL {
    static let allowedSchemes: Set<String> = ["http", "https", "mailto", "tel"]

    static func canOpen(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return allowedSchemes.contains(scheme)
    }

    /// Parses a string from the page and applies the scheme check.
    static func parse(_ string: String) -> URL? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)), canOpen(url) else { return nil }
        return url
    }
}
