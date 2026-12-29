// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DeckLinkKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "DeckLinkKit", targets: ["DeckLinkKit"]),
        .library(name: "DeckLinkAgentCore", targets: ["DeckLinkAgentCore"]),
    ],
    targets: [
        // Dùng chung cho iPhone và Mac: mô hình dữ liệu, giao thức, mã hoá, client.
        .target(name: "DeckLinkKit"),
        // Chỉ chạy trên macOS: máy chủ WebSocket, lưu cấu hình, thực thi action.
        .target(name: "DeckLinkAgentCore", dependencies: ["DeckLinkKit"]),
        .testTarget(name: "DeckLinkKitTests", dependencies: ["DeckLinkKit"]),
        .testTarget(name: "AgentCoreTests", dependencies: ["DeckLinkKit", "DeckLinkAgentCore"]),
    ]
)
