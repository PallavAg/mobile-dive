import CoreGraphics
import Foundation
import Vision

/// Finds words on the screen, on this phone. A step that names what it taps can
/// be planned before its screen is there, which saves a round trip to Gemini,
/// and lands in the middle of the words.
enum GeminiFinder {
    /// Single letters and digits are often misread, so they need coordinates.
    static func usable(_ words: String) -> Bool { plain(words).count >= 2 }
    static func same(_ a: String, _ b: String) -> Bool { plain(a) == plain(b) }
    private static func plain(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .…:：›>"))
    }
    /// Each place with exactly these words, as fractions of the screen. Part of
    /// a line isn't enough: "Delete" is also in "Don't Delete".
    /// `near` looks only at the lines around a place, which also reads small print.
    static func find(_ words: String, in frame: CGImage, near: CGPoint? = nil) throws -> [CGRect] {
        let height = CGFloat(frame.height), top = near.map { max(0, $0.y - 0.05) } ?? 0, share = near == nil ? 1 : min(0.1, 1 - top)
        guard let image = frame.cropping(to: CGRect(x: 0, y: (top * height).rounded(), width: CGFloat(frame.width), height: (share * height).rounded())) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["zh-Hant", "zh-Hans", "en-US"]
        // iOS may take the GPU away while another app is in front.
        for (stage, devices) in try request.supportedComputeStageDevices {
            if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
        try VNImageRequestHandler(cgImage: image).perform([request])
        let goal = plain(words)
        return (request.results ?? []).compactMap { found in
            guard let text = found.topCandidates(1).first?.string, plain(text) == goal else { return nil }
            let box = found.boundingBox
            return CGRect(x: box.minX, y: top + (1 - box.maxY) * share, width: box.width, height: box.height * share)
        }
    }
}
