import XCTest
@testable import HandMouseCore

final class ColorStickerTests: XCTestCase {
    // 칸 번호: 보통 채도는 색상 칸 그대로, 진한 채도는 + 24.
    private let blueStrong = 16 + ColorHistogram.hueBins   // 240도
    private let skinNormal = 1                             // 15~30도, 살색 근처

    /// 살색과 배경이 섞인 가짜 손 주변 색 분포. blue는 파랑 스티커 비율.
    private func histogram(skin: Float, blue: Float, seed: Int) -> [Float] {
        var h = [Float](repeating: 0, count: ColorHistogram.count)
        h[skinNormal] = skin
        h[2] = 0.05 + Float(seed % 3) * 0.01
        h[blueStrong] = blue
        return h
    }

    private func heldSet() -> [[Float]] {
        (0..<8).map { histogram(skin: 0.25 + Float($0 % 4) * 0.04, blue: 0.04 + Float($0 % 3) * 0.01, seed: $0) }
    }

    private func emptySet() -> [[Float]] {
        (0..<8).map { histogram(skin: 0.28 + Float($0 % 4) * 0.04, blue: Float($0 % 2) * 0.002, seed: $0 + 1) }
    }

    // MARK: 색 나누기

    func testPrimaryColorsLandInExpectedBins() {
        XCTAssertEqual(ColorHistogram.bin(red: 1, green: 0, blue: 0), 0 + ColorHistogram.hueBins)
        XCTAssertEqual(ColorHistogram.bin(red: 0, green: 1, blue: 0), 8 + ColorHistogram.hueBins)
        XCTAssertEqual(ColorHistogram.bin(red: 0, green: 0, blue: 1), 16 + ColorHistogram.hueBins)
        // 채도 0.5 → 보통 단계
        XCTAssertEqual(ColorHistogram.bin(red: 0.5, green: 0.5, blue: 1), 16)
    }

    func testDullColorsAreSkipped() {
        XCTAssertNil(ColorHistogram.bin(red: 0.5, green: 0.5, blue: 0.5), "회색")
        XCTAssertNil(ColorHistogram.bin(red: 1, green: 1, blue: 1), "흰색")
        XCTAssertNil(ColorHistogram.bin(red: 0.2, green: 0, blue: 0), "너무 어두움")
        XCTAssertNil(ColorHistogram.bin(red: 0.9, green: 0.75, blue: 0.65), "옅은 살색")
    }

    func testYCbCrConversion() {
        let gray = ColorHistogram.rgb(y: 128, cb: 128, cr: 128)
        XCTAssertEqual(gray.red, gray.green, accuracy: 1e-9)
        XCTAssertEqual(gray.green, gray.blue, accuracy: 1e-9)
        // Cb가 크면 파랑 쪽
        let bluish = ColorHistogram.rgb(y: 80, cb: 220, cr: 110)
        XCTAssertEqual(ColorHistogram.bin(red: bluish.red, green: bluish.green, blue: bluish.blue).map { $0 % ColorHistogram.hueBins }, 15)
        // Cr이 크면 빨강 쪽
        let reddish = ColorHistogram.rgb(y: 100, cb: 110, cr: 220)
        let bin = ColorHistogram.bin(red: reddish.red, green: reddish.green, blue: reddish.blue)
        XCTAssertNotNil(bin)
        XCTAssertTrue([23, 0, 1].contains(bin! % ColorHistogram.hueBins))
    }

    func testBuilderFractions() {
        var b = ColorHistogramBuilder()
        XCTAssertNil(b.fractions)
        b.add(red: 0, green: 0, blue: 1)
        b.add(red: 0, green: 0, blue: 1)
        b.add(red: 0.5, green: 0.5, blue: 0.5)
        b.add(red: 1, green: 0, blue: 0)
        let f = b.fractions!
        XCTAssertEqual(f.count, ColorHistogram.count)
        XCTAssertEqual(f[16 + ColorHistogram.hueBins], 0.5, accuracy: 1e-6)
        XCTAssertEqual(f[ColorHistogram.hueBins], 0.25, accuracy: 1e-6)
        XCTAssertEqual(f.reduce(0, +), 0.75, accuracy: 1e-6, "회색 점은 세지 않는다")
    }

    func testColorNames() {
        XCTAssertEqual(ColorHistogram.colorName(of: [16]), "파랑")
        XCTAssertEqual(ColorHistogram.colorName(of: [8, 9]), "초록")
        XCTAssertEqual(ColorHistogram.colorName(of: [23, 0]), "빨강", "0도를 넘어가는 범위")
        XCTAssertEqual(ColorHistogram.colorName(of: [21 + ColorHistogram.hueBins]), "분홍")
    }

    // MARK: 색 범위 고르기와 점수

    func testChoosesStickerColor() {
        let bins = ColorSticker.chooseBins(held: heldSet(), empty: emptySet())
        XCTAssertNotNil(bins)
        XCTAssertTrue(bins!.contains(blueStrong))
        XCTAssertFalse(bins!.contains(skinNormal), "살색은 양쪽에 다 있어 고르지 않는다")
    }

    func testNoDistinctColorWhenBothSetsLookTheSame() {
        let held = (0..<6).map { histogram(skin: 0.3, blue: 0, seed: $0) }
        let empty = (0..<6).map { histogram(skin: 0.3, blue: 0, seed: $0 + 1) }
        XCTAssertNil(ColorSticker.chooseBins(held: held, empty: empty))
        XCTAssertThrowsError(try ObjectProfile.calibrate(name: "x", held: held, empty: empty, method: .colorSticker)) { error in
            XCTAssertEqual(error as? ObjectCalibrationError, .noDistinctColor)
        }
    }

    func testScoreRange() {
        let held = heldSet()
        let empty = emptySet()
        let bins = [blueStrong]
        XCTAssertEqual(ColorSticker.score(histogram(skin: 0.3, blue: 0.2, seed: 0), bins: bins, held: held, empty: empty), 0)
        XCTAssertEqual(ColorSticker.score(histogram(skin: 0.3, blue: 0, seed: 0), bins: bins, held: held, empty: empty), 1)
        let mid = ColorSticker.score(histogram(skin: 0.3, blue: 0.025, seed: 0), bins: bins, held: held, empty: empty)!
        XCTAssertGreaterThan(mid, 0)
        XCTAssertLessThan(mid, 1)
    }

    func testCalibratedColorProfileDecides() throws {
        let p = try ObjectProfile.calibrate(name: "파랑 스티커 볼펜", held: heldSet(), empty: emptySet(), method: .colorSticker)
        XCTAssertEqual(p.method, .colorSticker)
        XCTAssertEqual(p.heldAccuracy, 1)
        XCTAssertEqual(p.emptyAccuracy, 1)
        XCTAssertGreaterThan(p.margin, 0)
        XCTAssertEqual(p.colorName, "파랑")
        XCTAssertTrue(p.isHeld(histogram(skin: 0.3, blue: 0.05, seed: 2)))
        XCTAssertFalse(p.isHeld(histogram(skin: 0.3, blue: 0.001, seed: 2)))
        XCTAssertNil(p.score([1, 2, 3]), "길이가 다르면 점수를 내지 않는다")
    }

    func testColorProfileNeedsHistogramLength() {
        let held = (0..<4).map { _ in [Float](repeating: 0.1, count: 10) }
        XCTAssertThrowsError(try ObjectProfile.calibrate(name: "x", held: held, empty: held, method: .colorSticker)) { error in
            XCTAssertEqual(error as? ObjectCalibrationError, .mismatchedDimensions)
        }
    }

    func testSwitchWorksWithColorProfile() throws {
        let p = try ObjectProfile.calibrate(name: "x", held: heldSet(), empty: emptySet(), method: .colorSticker)
        var s = ObjectSwitch(profile: p)
        _ = s.process(histogram(skin: 0.3, blue: 0.05, seed: 0), time: 0)
        let check = s.process(histogram(skin: 0.3, blue: 0.05, seed: 1), time: 0.35)
        XCTAssertTrue(check.isOn)
        XCTAssertFalse(check.needsReRegistration)
        // 모양 방식 특징값(길이가 다름)이 들어오면 다시 등록하라고 알린다.
        XCTAssertTrue(s.process([Float](repeating: 0, count: 768), time: 0.7).needsReRegistration)
    }

    func testRegistrationKeepsMethod() throws {
        var r = ObjectRegistration(name: "x", method: .colorSticker, samplesPerPhase: 3)
        for v in heldSet().prefix(3) { r.add(v) }
        for v in emptySet().prefix(3) { r.add(v) }
        XCTAssertEqual(r.phase, .done)
        XCTAssertEqual(try r.finish().method, .colorSticker)
    }

    // MARK: 저장 형식

    func testColorProfileRoundTrip() throws {
        let p = try ObjectProfile.calibrate(name: "x", held: heldSet(), empty: emptySet(),
                                            createdAt: Date(timeIntervalSince1970: 0), method: .colorSticker)
        let decoded = try JSONDecoder().decode(ObjectProfile.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(decoded, p)
    }

    func testOldProfileFileReadsAsShape() throws {
        let json = """
        {"name":"볼펜","held":[[1,0]],"empty":[[0,1]],"threshold":0.5,
         "heldAccuracy":1,"emptyAccuracy":1,"margin":0.2,"createdAt":0}
        """
        let p = try JSONDecoder().decode(ObjectProfile.self, from: Data(json.utf8))
        XCTAssertEqual(p.method, .shape)
        XCTAssertEqual(p.colorBins, [])
        XCTAssertNil(p.colorName)
    }
}
