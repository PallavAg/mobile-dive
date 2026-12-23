import CoreGraphics
import CoreText
import Foundation

/// Invented phone screens. No real app, person or account.
enum Fixture {
    static let width = 704, height = 1536
    struct Button { let text: String; let x, y: Double; var size: CGFloat = 34 }
    static func screen(_ buttons: [Button], shift: Double = 0, stripes: Bool = false, spinner: Int? = nil, shade: Double = 0.97) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(gray: shade, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if stripes {
            for row in 0..<14 where row % 2 == 0 {
                c.setFillColor(CGColor(gray: 0.45, alpha: 1))
                c.fill(CGRect(x: 60, y: Double(row) * 110 + shift, width: 560, height: 70))
            }
        }
        if let spinner {
            c.setFillColor(CGColor(gray: 0.2, alpha: 1))
            c.fill(CGRect(x: 330 + (spinner % 4) * 8, y: 760, width: 18, height: 18))
        }
        for b in buttons {
            let attributes = [kCTFontAttributeName: CTFontCreateWithName("PingFangTC-Regular" as CFString, b.size, nil),
                              kCTForegroundColorAttributeName: CGColor(gray: 0.05, alpha: 1)] as CFDictionary
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, b.text as CFString, attributes)!)
            c.textPosition = CGPoint(x: b.x * Double(width) - CTLineGetTypographicBounds(line, nil, nil, nil) / 2,
                                     y: (1 - b.y) * Double(height) - b.size / 3)
            CTLineDraw(line, c)
        }
        return c.makeImage()!
    }
}
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { print("FAIL line \(line): \(what)"); exit(1) }
    Count.checks += 1
}
enum Count { nonisolated(unsafe) static var checks = 0 }
