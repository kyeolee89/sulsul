// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Sulsul",
    platforms: [.macOS("26.0")],
    targets: [
        // 화면과 무관한 로직: 사전, 프롬프트, 받아쓰기, 다듬기, 단축키 판정
        .target(
            name: "SulsulCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // 메뉴바 앱
        .executableTarget(
            name: "Sulsul",
            dependencies: ["SulsulCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SulsulCoreTests",
            dependencies: ["SulsulCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
