// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Soft10LiveChat",
    platforms: [
        .iOS(.v14),
        // macOS is declared only so the pure logic and the unit tests can run with
        // `swift test` on a development Mac. The chat screen itself is iOS only.
        .macOS(.v11),
    ],
    products: [
        .library(name: "Soft10LiveChat", targets: ["Soft10LiveChat"]),
    ],
    targets: [
        .target(
            name: "Soft10LiveChat",
            resources: [.copy("Resources/PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "Soft10LiveChatTests",
            dependencies: ["Soft10LiveChat"]
        ),
    ]
)
