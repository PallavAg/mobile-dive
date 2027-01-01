import Foundation

/// A computer that connects back to this iPhone, so that no VPN is needed on it.
/// See Tools/Dive, and Computer for where the address comes from.
struct RelayRoute: Equatable, Sendable {
    static let usualPort: UInt16 = 27042
    static let onKey = "flight.relay"
    let host: String
    let port: UInt16
    init(host: String, port: UInt16) { self.host = host; self.port = port }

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
        guard Self.isHost(host) else { return nil }
        if let port {
            guard let number = UInt16(port), number > 0 else { return nil }
            self.port = number
        } else { self.port = Self.usualPort }
        self.host = host
    }
    static func isHost(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 253
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-_:%".unicodeScalars.contains($0)) }
    }

    static func on(in store: UserDefaults = .standard) -> Bool { store.bool(forKey: onKey) }
    /// The owner has picked between the VPN and a relay. Until then setup asks,
    /// so that iOS never offers a VPN to somebody who wants to do without.
    static func picked(in store: UserDefaults = .standard) -> Bool { store.object(forKey: onKey) != nil }
    /// Every address of every computer that offers a relay, the preferred one first.
    static func chosen(in store: UserDefaults = .standard) -> [Self] { Computer.all(in: store).flatMap(\.relays) }
}
