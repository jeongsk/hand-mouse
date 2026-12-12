#if os(macOS)
import CoreGraphics
import CoreVideo
import Foundation

/// 2단계 '물건 클러치' 자리 (설계 문서 '활성화 방식' 절, 사용자 아이디어).
///
/// 등록한 물건(볼펜, 지우개)을 손에 쥐고 있는지 1초에 2~3번 판정해,
/// `HandMouseEngine.setObjectHeld(_:)`로 알리면 키 클러치와 똑같이 클러치가 켜진다.
/// 엔진 쪽 연결점과 테스트는 이미 있고, 판정기는 아직 구현하지 않았다.
///
/// 구현 계획:
/// - 손 관절 영역을 넓혀 잘라낸 이미지로 Vision 이미지 특징값(feature print)을 만든다.
/// - 등록할 때 찍은 '쥔 손' 묶음과 '빈손' 묶음 사이 거리 기준값으로 판정한다.
/// - 연속 2번 '쥠'이면 켜고, 약 1초 동안 실패해야 끈다.
protocol ObjectClutchDetector: AnyObject {
    /// 판정 결과가 바뀔 때 부른다.
    var onHeldChanged: ((Bool) -> Void)? { get set }
    /// 카메라 프레임과 손 영역(정규화 좌표)을 넘긴다. 구현은 스스로 판정 빈도를 조절한다.
    func process(pixelBuffer: CVPixelBuffer, handBoundingBox: CGRect, time: Double)
}
#endif
