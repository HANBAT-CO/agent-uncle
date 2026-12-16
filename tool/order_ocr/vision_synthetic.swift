// swift tool/order_ocr/vision_synthetic.swift
// Offline synthetic-only benchmark. No image files, OCR text, or network IO.
import AppKit
import Foundation
import Vision

let samples = 25
let repeats = [12, 17]
let width = 1060
let lineSpacing = 34
let height = (samples + 3) * lineSpacing
let markets = ["디오트", "벨포스트", "제일평화", "청평화", "APM LUXE"]
struct Fixture {
    let image: CGImage
    let expected: [String]
}
func fixture(_ seed: Int) -> Fixture {
    let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
        (seed % 2 == 0 ? NSColor.white : NSColor.black).setFill()
        rect.fill()
        let ink: NSColor = seed % 2 == 0 ? .black : .white
        let font = NSFont.systemFont(ofSize: 24, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        ("합성 데이터 · 주소 없는 머리말" as NSString).draw(at: NSPoint(x: 30, y: height - 45), withAttributes: attrs)
        for row in 0..<samples {
            let address = String(format: "%d-%03d", (row + seed) % 7 + 1, seed * samples + row + 1)
            let market = markets[(seed + row * 3) % markets.count]
            let action = ["대납", "픽업", "반품", "교환", "취소"][row % 5]
            ("\(market)  \(address)  가상점  \(action)" as NSString)
                .draw(at: NSPoint(x: 30, y: height - 80 - row * lineSpacing), withAttributes: attrs)
        }
        return true
    }
    var rect = NSRect(x: 0, y: 0, width: width, height: height)
    let expected = (0..<samples).map { row in
        String(format: "%d-%03d", (row + seed) % 7 + 1, seed * samples + row + 1)
    }
    guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
        fatalError("Synthetic render failed")
    }
    return Fixture(image: cg, expected: expected)
}
let token = try NSRegularExpression(pattern: #"(?<![0-9])[1-7]\s*[-–—]\s*[0-9]{3}(?![0-9])"#)
func tokens(_ input: String) -> [String] {
    let text = input.precomposedStringWithCompatibilityMapping
    return token.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
        guard let span = Range(match.range, in: text) else { return nil }
        return String(text[span]).filter { !$0.isWhitespace }.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
    }
}
var perImage: [(matches: Int, extra: Int, wrongOrder: Bool, ocrMs: Double)] = []
for seed in 0..<(repeats.max() ?? 0) {
    let input = fixture(seed)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["ko-KR", "en-US"]
    request.usesLanguageCorrection = false
    let begin = ProcessInfo.processInfo.systemUptime
    try VNImageRequestHandler(cgImage: input.image, options: [:]).perform([request])
    let ocrMs = (ProcessInfo.processInfo.systemUptime - begin) * 1000
    let recognized = (request.results ?? []).sorted {
        if abs($0.boundingBox.midY - $1.boundingBox.midY) < 0.008 {
            return $0.boundingBox.minX < $1.boundingBox.minX
        }
        return $0.boundingBox.midY > $1.boundingBox.midY
    }.flatMap { tokens($0.topCandidates(1).first?.string ?? "") }
    let wanted = Set(input.expected)
    let correct = recognized.filter { wanted.contains($0) }
    perImage.append((Set(correct).count, recognized.count - Set(correct).count,
                     correct != input.expected.filter { Set(correct).contains($0) }, ocrMs))
}
for count in repeats {
    let runs = perImage.prefix(count)
    let matched = runs.reduce(0) { $0 + $1.matches }
    let extra = runs.reduce(0) { $0 + $1.extra }
    let orderErrors = runs.filter { $0.wrongOrder }.count
    let total = count * samples
    let latencies = runs.map(\.ocrMs).sorted()
    let median = Int(latencies[(count - 1) / 2].rounded())
    let p95 = Int(latencies[Int(ceil(Double(count) * 0.95)) - 1].rounded())
    print("photos=\(count) expected=\(total) matched=\(matched) missing=\(total - matched) unexpected_or_duplicate=\(extra) order_errors=\(orderErrors) ocr_median_ms=\(median) ocr_p95_ms=\(p95)")
}
