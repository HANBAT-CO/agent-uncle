import Foundation

// 저장소의 합성 표에서만 실행한다. 원본 주문서나 카톡 화면은 필요하지 않다.
@main
struct CheckUnitRegions {
    @available(macOS 13.0, *)
    static func run() throws {
        typealias Box = [String: Double]
        let data = try Data(contentsOf: URL(fileURLWithPath: "test/fixtures/synthetic-order.png"))
        let top: Box = ["x": 0.03, "y": 416.0 / 650, "w": 0.21, "h": 32.0 / 650]
        let bottom: Box = ["x": 0.03, "y": 472.0 / 650, "w": 0.21, "h": 32.0 / 650]
        let invalid: [Box] = [
            [:], ["x": 0, "y": 0, "w": 1, "h": 1],
            ["x": -0.1, "y": 0, "w": 1, "h": 0.1],
            ["x": 0, "y": 0, "w": 0, "h": 0.1],
            ["x": 0, "y": 0, "w": 0.5, "h": 0],
            ["x": 0, "y": 0.99, "w": 0.2, "h": 0.1],
            ["x": 0.95, "y": 0, "w": 0.2, "h": 0.1],
            ["x": .nan, "y": 0, "w": 0.2, "h": 0.1],
            ["x": 0, "y": 0, "w": .infinity, "h": 0.1],
            ["x": 0, "y": 0, "w": 0.2, "h": 0.11],
        ]
        let empty = try OrderTextReader.rereadUnits(data, regions: [])
        precondition(empty.isEmpty)
        do {
            _ = try OrderTextReader.rereadUnits(data, regions: Array(repeating: top, count: 13))
            fatalError("영역 수 초과")
        } catch OrderTextReader.Failure.invalidRegions {}
        for bad in [Data(), Data([1, 2, 3]), Data(repeating: 9, count: 10 * 1024 * 1024 + 1)] {
            do {
                _ = try OrderTextReader.rereadUnits(bad, regions: [top])
                fatalError("잘못된 이미지 허용")
            } catch OrderTextReader.Failure.invalidImage {}
        }
        let reads = try OrderTextReader.rereadUnits(data, regions: [top] + invalid + [bottom])
        let encoded = try JSONEncoder().encode(reads)
        let decoded = try JSONDecoder().decode([[[String]]].self, from: encoded)
        precondition(decoded.count == 12 && decoded.allSatisfy { $0.count == 2 })
        precondition(decoded[1...10].allSatisfy { $0 == [[], []] })
        for (index, number) in [(0, "1000"), (11, "2000")] {
            precondition(decoded[index].allSatisfy { $0.joined().contains(number) })
        }
        print("영역별 두 번 판독, 잘못된 입력 차단, JSON 순서 유지 확인")
    }

    static func main() throws {
        guard #available(macOS 13.0, *) else { fatalError("macOS 13 이상이 필요합니다.") }
        try run()
    }
}
