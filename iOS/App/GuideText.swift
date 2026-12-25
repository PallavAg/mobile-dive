// Docs/Troubleshooting.md, read inside the app.
import Foundation

/// One section of the guide, in pieces a page can show.
struct GuideText: Identifiable, Equatable {
    enum Piece: Equatable { case words(String), steps([String]), points([String]) }
    let id: String
    /// "MD-31" for a problem with a code.
    let code: String?
    let title: String
    /// The chapter it belongs to.
    let chapter: String
    var pieces = [Piece]()

    static let all: [Self] = Bundle.main.url(forResource: "Guide", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(read) ?? []
    static func about(_ code: String) -> Self? { all.first { $0.code == code } }

    static func read(_ text: String) -> [Self] {
        var found = [Self](), chapter = "", lines = [String]()
        func piece(_ block: [String]) -> Piece? {
            guard let first = block.first else { return nil }
            func list(_ mark: (String) -> String?) -> [String] {
                block.reduce(into: []) { items, line in
                    if let item = mark(line) { items.append(item) } else if !items.isEmpty { items[items.count - 1] += " " + line }
                }.map(plain)
            }
            if first.hasPrefix("1. ") { return .steps(list { $0.firstMatch(of: #/^\d+\. (.*)$/#).map { String($0.1) } }) }
            if first.hasPrefix("- ") { return .points(list { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : nil }) }
            if first.hasPrefix("|") {
                // A table with two columns reads as "name: what it means".
                return .points(block.dropFirst(2).map { row in
                    plain(row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.enumerated()
                        .map { $0.offset == 0 ? "**" + $0.element.replacingOccurrences(of: "`", with: "") + "**" : $0.element }.joined(separator: ": "))
                })
            }
            return .words(plain(block.joined(separator: " ")))
        }
        func close() {
            defer { lines = [] }
            guard !found.isEmpty, found[found.count - 1].pieces.isEmpty else { return }
            found[found.count - 1].pieces = lines.split(separator: "", omittingEmptySubsequences: true).compactMap { piece(Array($0)) }
        }
        for line in text.components(separatedBy: "\n") {
            guard let heading = line.firstMatch(of: #/^(##|###) (.*)$/#) else {
                // What an app shows as the title is the first bold line of a code's section.
                if let last = found.last, last.code != nil, last.title.isEmpty, let title = line.firstMatch(of: #/^\*\*(.*)\*\*$/#) {
                    found[found.count - 1] = Self(id: last.id, code: last.code, title: String(title.1), chapter: last.chapter)
                } else if !found.isEmpty { lines.append(line.trimmingCharacters(in: .whitespaces)) }
                continue
            }
            close()
            let name = String(heading.2), code = name.hasPrefix("MD-") ? name : nil
            if heading.1 == "##" { chapter = name }
            found.append(Self(id: name, code: code, title: code == nil ? name : "", chapter: chapter))
        }
        close()
        // A chapter with nothing of its own is only a heading.
        return found.filter { !$0.pieces.isEmpty }
    }
    /// Links to other sections and to the web are left as their words.
    private static func plain(_ text: String) -> String {
        text.replacing(#/\[([^\]]*)\]\([^)]*\)/#) { String($0.1) }.replacingOccurrences(of: "`", with: "")
    }
}
