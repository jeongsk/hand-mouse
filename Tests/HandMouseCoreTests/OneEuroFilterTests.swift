import XCTest
@testable import HandMouseCore

final class OneEuroFilterTests: XCTestCase {
    func testFirstSamplePassesThrough() {
        var f = OneEuroFilter(minCutoff: 1, beta: 0)
        XCTAssertEqual(f.filter(0.42, time: 0), 0.42)
    }

    func testConstantInputStaysConstant() {
        var f = OneEuroFilter(minCutoff: 1, beta: 5)
        var out = 0.0
        for i in 0..<60 {
            out = f.filter(0.3, time: Double(i) / 30)
        }
        XCTAssertEqual(out, 0.3, accuracy: 1e-12)
    }

    func testStepConvergesTowardNewValue() {
        var f = OneEuroFilter(minCutoff: 1, beta: 0)
        _ = f.filter(0, time: 0)
        var out = 0.0
        for i in 1...90 {
            out = f.filter(1, time: Double(i) / 30)
        }
        XCTAssertGreaterThan(out, 0.99)
        XCTAssertLessThanOrEqual(out, 1)
    }

    func testJitterIsReduced() {
        // 결정적인 의사 난수로 떨림을 만든다.
        var seed: UInt64 = 12345
        func noise() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53) - 0.5
        }
        var f = OneEuroFilter(minCutoff: 1, beta: 10)
        var rawVar = 0.0, filteredVar = 0.0
        for i in 0..<300 {
            let raw = 0.5 + noise() * 0.004
            let out = f.filter(raw, time: Double(i) / 30)
            if i > 30 {
                rawVar += (raw - 0.5) * (raw - 0.5)
                filteredVar += (out - 0.5) * (out - 0.5)
            }
        }
        XCTAssertLessThan(filteredVar, rawVar * 0.25, "떨림이 충분히 줄지 않았다")
    }

    func testHigherBetaFollowsFastMotionWithLessLag() {
        func lag(beta: Double) -> Double {
            var f = OneEuroFilter(minCutoff: 1, beta: beta)
            var out = 0.0
            var value = 0.0
            for i in 0..<15 {
                value = Double(i) * 0.03 // 초당 카메라 폭 0.9 정도의 빠른 이동
                out = f.filter(value, time: Double(i) / 30)
            }
            return value - out
        }
        XCTAssertLessThan(lag(beta: 20), lag(beta: 0))
    }

    func testResetForgetsHistory() {
        var f = OneEuroFilter(minCutoff: 1, beta: 0)
        _ = f.filter(0, time: 0)
        _ = f.filter(0, time: 1.0 / 30)
        f.reset()
        XCTAssertEqual(f.filter(5, time: 2.0 / 30), 5)
    }
}
