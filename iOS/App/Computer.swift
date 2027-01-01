import Foundation

/// A computer of the owner's that Mobile Dive knows, by its code from `dive pair`
/// or by an address the owner typed. Its name and addresses never appear in a report.
struct Computer: Codable, Equatable, Identifiable, Sendable {
    static let key = "flight.computers", most = 6
    private(set) var id = UUID()
    /// Empty when only an address is known.
    private(set) var name = ""
    /// The same computer, the preferred address first.
    private(set) var hosts: [String]
    /// The port of its relay, if it offers one. See Tools/Dive.
    private(set) var relay: UInt16?

    var shown: String { name.isEmpty ? hosts[0] : name }
    var relays: [RelayRoute] { relay.map { port in hosts.map { RelayRoute(host: $0, port: port) } } ?? [] }

    /// `dive2.`, then JSON in base64url. Entries this version doesn't know are left alone.
    init?(code: String) {
        struct Offer: Decodable { let name: String, hosts: [String], relay: UInt16? }
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count < 4096, text.hasPrefix("dive2.") else { return nil }
        let plain = text.dropFirst(6).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4)),
              let offer = try? JSONDecoder().decode(Offer.self, from: data),
              (1...Self.most).contains(offer.hosts.count), offer.hosts.allSatisfy(RelayRoute.isHost), offer.relay != 0 else { return nil }
        name = String(offer.name.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces).prefix(60))
        hosts = offer.hosts; relay = offer.relay
    }
    /// One or more addresses of one relay, separated by commas.
    init?(typed: String) {
        let parts = typed.split { $0 == "," || $0.isWhitespace }.map { RelayRoute(String($0)) }
        let routes = parts.compactMap { $0 }
        guard (1...Self.most).contains(parts.count), routes.count == parts.count, Set(routes.map(\.port)).count == 1 else { return nil }
        hosts = Self.once(routes.map(\.host)); relay = routes[0].port
    }

    static func list(_ data: Data) -> [Self] { (try? JSONDecoder().decode([Self].self, from: data)) ?? [] }
    static func data(_ list: [Self]) -> Data { (try? JSONEncoder().encode(list)) ?? Data() }
    static func all(in store: UserDefaults = .standard) -> [Self] { list(store.data(forKey: key) ?? Data()) }

    /// A computer that is there already, which an address in common shows, is
    /// brought up to date in its place. A code knows every address, so it
    /// also joins entries that turn out to be the same computer.
    static func adding(_ new: Self, to list: [Self]) -> [Self] {
        let mine = Set(new.hosts.map { $0.lowercased() })
        guard let place = list.firstIndex(where: { $0.hosts.contains { mine.contains($0.lowercased()) } }) else { return list + [new] }
        var list = list, next = new
        let old = list[place]
        next.id = old.id
        // A typed address says less than a code, so it only adds to what is known.
        if new.name.isEmpty { next.name = old.name; next.hosts = Array(once(old.hosts + new.hosts).suffix(most)) }
        next.relay = new.relay ?? old.relay
        list[place] = next
        return new.name.isEmpty ? list : list.filter { one in one.id == next.id || !one.hosts.contains { mine.contains($0.lowercased()) } }
    }
    /// In front of `place`, or at the end without one.
    static func moving(_ ids: [UUID], before place: UUID?, in list: [Self]) -> [Self] {
        let moved = ids.compactMap { id in list.first { $0.id == id } }
        var rest = list.filter { !ids.contains($0.id) }
        rest.insert(contentsOf: moved, at: place.flatMap { id in rest.firstIndex { $0.id == id } } ?? rest.endIndex)
        return rest
    }

    private static func once(_ hosts: [String]) -> [String] {
        hosts.reduce(into: []) { all, host in if !all.contains(where: { $0.lowercased() == host.lowercased() }) { all.append(host) } }
    }
}
