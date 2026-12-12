// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HandMouse",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "HandMouse", targets: ["HandMouse"]),
        .library(name: "HandMouseCore", targets: ["HandMouseCore"]),
    ],
    targets: [
        // 카메라·키보드·커서와 무관한 순수 로직. 어느 플랫폼에서나 빌드·테스트된다.
        .target(name: "HandMouseCore"),
        // macOS 메뉴 막대 앱 (AVFoundation, Vision, CoreGraphics, AppKit, SwiftUI)
        .executableTarget(
            name: "HandMouse",
            dependencies: ["HandMouseCore"]
        ),
        .testTarget(
            name: "HandMouseCoreTests",
            dependencies: ["HandMouseCore"]
        ),
    ]
)
