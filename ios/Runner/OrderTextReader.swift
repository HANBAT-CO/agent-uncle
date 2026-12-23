import Foundation
import ImageIO
import Vision
import CoreGraphics

@available(iOS 16.0, macOS 13.0, *)
enum OrderTextReader {
    enum Failure: Error { case invalidImage, invalidRegions, unsupportedLanguage }
    struct Line: Encodable {
        let x, y, w, h: Double
        let text: String
        let confidence: Float
        var bubbleId: Int?
        // 소매처 제목 전용. -1은 말풍선이 없는 흰 목록이고 nil은 근거 없음.
        var messageId: Int?
    }
    struct Page: Encodable {
        let bubble: Bool
        let small: Bool
        let scans: [[Line]]
    }

    static func recognize(_ image: CGImage, _ orientation: CGImagePropertyOrientation,
                          region: CGRect? = nil) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let languages = try request.supportedRecognitionLanguages()
        guard let korean = languages.first(where: { $0.hasPrefix("ko") }) else { throw Failure.unsupportedLanguage }
        request.recognitionLanguages = [korean] + languages.filter { $0 == "en-US" }
        request.usesLanguageCorrection = false
        if let region { request.regionOfInterest = region }
        try VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { item -> Line? in
            guard let top = item.topCandidates(1).first else { return nil }
            let r = item.boundingBox
            return Line(x: r.minX, y: 1-r.maxY, w: r.width, h: r.height,
                        text: top.string, confidence: top.confidence)
        }
        return lines.sorted { $0.y == $1.y ? $0.x < $1.x : $0.y < $1.y }
    }
    static func bitmap(_ image: CGImage, _ scale: Int, _ q: CGInterpolationQuality) throws -> CGContext {
        let w = image.width * scale, h = image.height * scale
        guard let ctx = CGContext(data:nil, width:w, height:h, bitsPerComponent:8, bytesPerRow:4*w,
          space:CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { throw Failure.invalidImage }
        let box=CGRect(x:0,y:0,width:w,height:h)
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(box)
        ctx.interpolationQuality=q
        ctx.draw(image,in:box)
        return ctx
    }
    // A weak pixel cue. The parser also checks for chat UI or order content.
    static func hasBubble(_ image: CGImage, _ lines: inout [Line], _ upright: Bool) throws -> Bool {
        let ctx=try bitmap(image,1,.none)
        guard let p=ctx.data?.assumingMemoryBound(to:UInt8.self) else { return false }
        var yellow=0, blue=0, white=0, n=0
        for y in stride(from:0, to:ctx.height, by:max(1,ctx.height/140)) {
            for x in stride(from:0, to:ctx.width, by:max(1,ctx.width/100)) {
                let k = (y*ctx.width+x)*4
                let r=Int(p[k]), g=Int(p[k+1]), b=Int(p[k+2])
                if r >= 245 && g > 205 && g <= 245 && b < 75 { yellow += 1 }
                if r > 125 && r < 210 && g > r+9 && g < r+38 && b > g+4 && b < g+38 { blue += 1 }
                if min(r,g,b) > 244 { white += 1 }
                n+=1
            }
        }
        let chat = yellow*100 > n && blue*50 > n || blue*10 > n && white*20 > n
        if !chat, upright, white * 4 > n * 3, blue * 100 < n, yellow * 100 < n {
            for index in lines.indices { lines[index].messageId = -1 }
        }
        guard chat, upright, !lines.isEmpty else { return chat }
        // 같은 왼쪽 여백 색이 두 줄 사이에서 끊어지지 않을 때만 이어 읽을 수 있다.
        func background(_ x:Int,_ y:Int) -> Int {
            let k = (y * ctx.width + x) * 4
            let (r,g,b) = (Int(p[k]),Int(p[k+1]),Int(p[k+2]))
            if min(r,g,b) > 244 { return 1 }
            if r >= 245 && g > 205 && g <= 245 && b < 75 { return 2 }
            return 0
        }
        var group = 0
        for i in 1..<lines.count {
            let a = lines[i-1], b = lines[i]
            let x = Int(min(a.x,b.x)*Double(ctx.width)) - max(2,ctx.width/160)
            let y0 = Int((a.y+a.h/2)*Double(ctx.height))
            let y1 = Int((b.y+b.h/2)*Double(ctx.height))
            guard x >= 0, x < ctx.width, y0 >= 0, y0 < y1, y1 < ctx.height,
                  abs(a.x-b.x) < 0.04, b.y-a.y < 3*max(a.h,b.h),
                  background(x,y0) != 0,
                  (y0...y1).allSatisfy({ background(x,$0) == background(x,y0) }) else {
                group += 1
                continue
            }
            // 소매처 제목 뒤에 빈 줄이 있어도 같은 말풍선 색이 이어질 때만 묶는다.
            // 상호를 다음 줄에서 찾는 기존 bubbleId의 거리 제한은 그대로 둔다.
            let scope = a.messageId ?? (i - 1)
            lines[i-1].messageId = scope
            lines[i].messageId = scope
            guard b.y-a.y < 2*max(a.h,b.h) else {
                group += 1
                continue
            }
            lines[i-1].bubbleId = group
            lines[i].bubbleId = group
        }
        return chat
    }
    private static func decode(_ input: Data) throws -> (CGImage, CGImagePropertyOrientation) {
        guard !input.isEmpty, input.count <= 10 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(input as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              ["public.png", "public.jpeg"].contains(type),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 40000000 / height,
              let original = CGImageSourceCreateImageAtIndex(source,0,nil)
        else { throw Failure.invalidImage }
        let orientation = CGImagePropertyOrientation(rawValue:
            (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1) ?? .up
        return (original, orientation)
    }

    // 한 줄씩만 다시 읽는다. 실패한 자리도 보존해 다른 주문의 결과가 붙지 않게 한다.
    static func rereadUnits(_ input: Data, regions: [[String: Double]]) throws -> [[[String]]] {
        guard regions.count <= 12 else { throw Failure.invalidRegions }
        guard !regions.isEmpty else { return [] }
        let (image, orientation) = try decode(input)
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        return regions.map { box -> [[String]] in
            guard let x = box["x"], let y = box["y"], let w = box["w"], let h = box["h"],
                  x >= 0, y >= 0, w > 0, h > 0, h <= 0.10, x + w <= 1, y + h <= 1
            else { return [[], []] }
            // 앱의 왼쪽 위 기준 좌표를 Vision의 왼쪽 아래 기준으로 변환한다.
            let line = CGRect(x: x, y: 1 - y - h, width: w, height: h)
            do {
                return try [0.2, 0.4].map { pad in
                    let region = line.insetBy(dx: -0.012, dy: -pad * h).intersection(bounds)
                    return try autoreleasepool {
                        try recognize(image, orientation, region: region).map(\.text)
                    }
                }
            } catch {
                return [[], []]
            }
        }
    }

    static func read(_ input: Data) throws -> Page {
        let (original, orientation) = try decode(input)
        let width = original.width, height = original.height
        var primary = try recognize(original,orientation)
        guard primary.count <= 2500 else { throw Failure.invalidImage }
        let bubble = try hasBubble(original,&primary,orientation == .up)
        let small = min(width,height) < 560 && max(width,height) <= 1600 && width*height <= 850000
        var scans=[primary]
        if small {
            for (scale,q) in [(2,CGInterpolationQuality.high),(3,.none)] {
                let pass=try autoreleasepool { () throws -> [Line] in
                    guard let copy=try bitmap(original,scale,q).makeImage() else { throw Failure.invalidImage }
                    return try recognize(copy,orientation)
                }
                scans.append(pass)
            }
        }
        return Page(bubble:bubble,small:small,scans:scans)
    }
}
