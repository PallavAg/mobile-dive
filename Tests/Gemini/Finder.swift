import CoreGraphics
import Foundation

@main struct FinderChecks {
    static func main() throws {
        let screen = Fixture.screen([.init(text: "Send", x: 0.8, y: 0.2), .init(text: "Sender", x: 0.3, y: 0.4), .init(text: "Display & Brightness", x: 0.4, y: 0.6), .init(text: "顯示與亮度", x: 0.4, y: 0.7),
                                     .init(text: "Edit", x: 0.2, y: 0.8), .init(text: "Edit", x: 0.8, y: 0.8)])
        func at(_ words: String, near: CGPoint? = nil) throws -> [CGPoint] { try GeminiFinder.find(words, in: screen, near: near).map { CGPoint(x: $0.midX, y: $0.midY) } }
        for (words, x, y) in [("send", 0.8, 0.2), ("Display & Brightness", 0.4, 0.6), ("顯示與亮度", 0.4, 0.7)] {
            let found = try at(words)
            expect(found.count == 1 && abs(found[0].x - x) < 0.02 && abs(found[0].y - y) < 0.01, "\(words): \(found)")
        }
        expect(try at("Edit").count == 2 && at("Delete").isEmpty && at("Bright").isEmpty && at("亮度").isEmpty, "twice, never and only in part")
        let near = try at("Send", near: CGPoint(x: 0.7, y: 0.22))
        expect(near.count == 1 && abs(near[0].y - 0.2) < 0.01, "in a band: \(near)")
        expect(!GeminiFinder.usable("7") && GeminiFinder.usable("OK"), "single characters need coordinates")
        print("Passed \(Count.checks) checks of finding words on the screen.")
    }
}
