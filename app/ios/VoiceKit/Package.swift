// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = []
var dependencies: [Package.Dependency] = []
var targets: [Target] = [
    // 英単語の読み。Linuxでもテストできる
    .target(name: "EnglishReading", resources: [.copy("kanalizer.safetensors"), .copy("kanalizer-LICENSE.txt")]),
    .testTarget(name: "EnglishReadingTests", dependencies: ["EnglishReading"]),
]

#if os(macOS)
products = [.library(name: "DeviceVoice", targets: ["DeviceVoice"])]
dependencies = [.package(path: "../..")]
targets += [
    // 声を作る部分。VOICEVOX ONNX RuntimeにはMac用が無いため、iPhoneとシミュレーターでだけ組み立てられる
    .target(name: "DeviceVoice", dependencies: [.product(name: "DubKit", package: "app"), "EnglishReading", "voicevox_core", "voicevox_onnxruntime"],
            resources: [.copy("Dictionary")]),
    .binaryTarget(
        name: "voicevox_core",
        url: "https://github.com/VOICEVOX/voicevox_core/releases/download/0.17.3/voicevox_core-xcframework-0.17.3.zip",
        checksum: "5d614c72324c4ed1d46878e420cad3cb1afda519a7e17341caa2bfa568c53cc3"),
    .binaryTarget(name: "voicevox_onnxruntime", path: "Frameworks/voicevox_onnxruntime.xcframework"), // ../parts.shが取り寄せる
]
#endif

let package = Package(name: "VoiceKit", platforms: [.iOS(.v17), .macOS(.v14)], products: products, dependencies: dependencies, targets: targets)
