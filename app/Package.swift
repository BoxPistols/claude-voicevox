// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = []
var targets: [Target] = [
    // 画面を持たない部分。MacでもiPhoneでも同じものを使い、Linuxでもテストできる
    .target(name: "DubKit"),
    .testTarget(name: "DubKitTests", dependencies: ["DubKit", "StandIn"]),
    // VOICEVOX・DeepL・動画のページの身代わり。テストでは外部と通信しない
    .target(name: "StandIn", path: "Tests/StandIn", exclude: ["server.py", "watch.html", "video.mp4", "parts-video.mp4", "parts-audio.mp4"]),
]

#if os(macOS)
products = [
    .executable(name: "Koekae", targets: ["Koekae"]),
    // iPhone版 (ios/) が使う
    .library(name: "DubKit", targets: ["DubKit"]), .library(name: "DubPlayer", targets: ["DubPlayer"]),
]
targets += [
    // 動画のページと声の再生。WebKitとAVFoundationを使う。iPhone版でもそのまま使える
    .target(name: "DubPlayer", dependencies: ["DubKit"], resources: [.embedInCode("page.js")]),
    .testTarget(name: "DubPlayerTests", dependencies: ["DubPlayer", "StandIn"]),
    // Macの画面
    .executableTarget(name: "Koekae", dependencies: ["DubKit", "DubPlayer"]),
]
#endif

let package = Package(name: "Koekae", platforms: [.macOS(.v14), .iOS(.v17)], products: products, targets: targets)
