import Foundation

/// A computer that connects back to this iPhone, so that no VPN is needed on it.
/// See Tools/Relay. The address is the owner's own entry and never
/// appears in a report.
struct RelayRoute: Equatable, Sendable {
    static let usualPort: UInt16 = 27042
    static let onKey = "flight.relay", addressKey = "flight.relay.address", knownKey = "flight.relay.known"
    let host: String
    let port: UInt16

    /// A name or address, with a port if it isn't the usual one.
    init?(_ text: String) {
        var host = text.trimmingCharacters(in: .whitespacesAndNewlines), port: String?
        if host.hasPrefix("[") {
            guard let end = host.firstIndex(of: "]") else { return nil }
            let rest = host[host.index(after: end)...]
            guard rest.isEmpty || rest.hasPrefix(":") else { return nil }
            if !rest.isEmpty { port = String(rest.dropFirst()) }
            host = String(host[host.index(after: host.startIndex)..<end])
        } else if host.filter({ $0 == ":" }).count == 1, let colon = host.firstIndex(of: ":") {
            port = String(host[host.index(after: colon)...])
            host = String(host[..<colon])
        }
        guard !host.isEmpty, host.count <= 253,
              host.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-_:%".unicodeScalars.contains($0)) })
        else { return nil }
        if let port {
            guard let number = UInt16(port), number > 0 else { return nil }
            self.port = number
        } else { self.port = Self.usualPort }
        self.host = host
    }
    var text: String {
        let name = host.contains(":") ? "[\(host)]" : host
        return port == Self.usualPort ? (host.contains(":") ? host : name) : "\(name):\(port)"
    }

    static func on(in store: UserDefaults = .standard) -> Bool { store.bool(forKey: onKey) }
    /// The owner has picked between the VPN and a relay. Until then setup asks,
    /// so that iOS never offers a VPN to somebody who wants to do without.
    static func picked(in store: UserDefaults = .standard) -> Bool { store.object(forKey: onKey) != nil }
    static func chosen(in store: UserDefaults = .standard) -> [Self]? { list(store.string(forKey: addressKey) ?? "") }

    /// Several relays, the preferred one first. Nil if any of them is no address.
    static func list(_ text: String) -> [Self]? {
        let parts = text.split { $0 == "," || $0.isWhitespace }.map { Self(String($0)) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Relays that have worked, latest first, to choose from without typing.
    static func known(in store: UserDefaults = .standard) -> [String] { store.stringArray(forKey: knownKey) ?? [] }
    func worked(in store: UserDefaults = .standard) {
        store.set(Array(([text] + Self.known(in: store).filter { $0 != text }).prefix(4)), forKey: Self.knownKey)
    }
}
