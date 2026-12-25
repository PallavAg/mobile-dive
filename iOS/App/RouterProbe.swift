import Foundation
import UIKit

/// One tap on a drawn keypad, asked for the way a call does. It shows whether a
/// model sees, uses tools and counts as expected before a call depends on it.
enum RouterProbe {
    enum Outcome: Equatable {
        case hit(seconds: Double)
        /// Right, once its numbers are read the other way.
        case turned(pixels: Bool)
        case missed
        case failed(String)
    }
    private static let target = (column: 2, row: 1), columns = 3, rows = 4

    static func run(_ setup: RouterSetup) async -> Outcome {
        let service = setup.hands.service
        guard let key = RouterVault.read(service) else { return .failed("Connect \(service.name) first.") }
        guard let image = keypad().cgImage, let photo = ScreenPatch.photo(image, tall: setup.tuning.side ?? 1024) else { return .missed }
        let hands = setup.fitted, size = (Double(photo.width), Double(photo.height))
        let words = [ClaudeWire.photo(photo.data, words: "Tap the 6." + (hands.pixels ? " The screen now, \(photo.width) by \(photo.height) pixels:" : " The screen now:"))]
        guard let request = try? setup.request(words, hands: hands, folds: false, key: key, stream: false, timeout: 30) else { return .missed }
        let http = URLSession(configuration: .ephemeral)
        // So the time is the model's and not the first connection's.
        _ = try? await http.data(for: service.hello(key: key, timeout: 10))
        let start = ContinuousClock.now
        guard let (data, response) = try? await http.data(for: request) else { return .failed("No answer in time.") }
        let spent = (ContinuousClock.now - start) / .seconds(1)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let trouble = ClaudeTrouble(status: status, body: data, service: service)
        // OpenRouter can report a failure inside a good answer.
        guard status == 200, trouble.said.isEmpty else {
            // The service names the setting that didn't fit.
            return .failed([200, 400].contains(status) && !trouble.said.isEmpty ? "\(service.name) says: " + trouble.said.prefix(200) : trouble.message)
        }
        guard let step = service.step(in: data), let input = try? ClaudeWire.data(step.input) else { return .missed }
        let name = step.name, arguments = String(decoding: input, as: UTF8.self)
        func right(_ pixels: Bool) -> Bool {
            guard case .tap(let x, let y) = PhoneMove.read(name, arguments, size: pixels ? size : (1000, 1000)) else { return false }
            return spot(target.column, target.row).contains(CGPoint(x: x, y: y))
        }
        return right(hands.pixels) ? .hit(seconds: spent) : right(!hands.pixels) ? .turned(pixels: !hands.pixels) : .missed
    }

    /// Where a key is, as fractions of the screen. The six is off center, so
    /// pixels and thousandths land in different places.
    private static func spot(_ column: Int, _ row: Int) -> CGRect {
        CGRect(x: 0.08 + 0.3 * Double(column), y: 0.4 + 0.12 * Double(row), width: 0.24, height: 0.1)
    }
    private static func keypad() -> UIImage {
        let size = CGSize(width: 603, height: 1311), format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for row in 0..<rows {
                for column in 0..<columns {
                    let part = spot(column, row)
                    let box = CGRect(x: part.minX * size.width, y: part.minY * size.height, width: part.width * size.width, height: part.height * size.height)
                    UIColor(white: 0.9, alpha: 1).setFill()
                    UIBezierPath(roundedRect: box, cornerRadius: 28).fill()
                    let sign = NSAttributedString(string: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"][row * columns + column],
                                                  attributes: [.font: UIFont.systemFont(ofSize: 58), .foregroundColor: UIColor.black])
                    let bounds = sign.size()
                    sign.draw(at: CGPoint(x: box.midX - bounds.width / 2, y: box.midY - bounds.height / 2))
                }
            }
        }
    }
}
