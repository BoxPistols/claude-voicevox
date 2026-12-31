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
    .binaryTarget(
        name: "voicevox_onnxruntime",
        url: "https://github.com/VOICEVOX/onnxruntime-builder/releases/download/voicevox_onnxruntime-1.23.2/voicevox_onnxruntime-ios-xcframework-1.23.2.zip",
        checksum: "c9c33b2653125441d6a2475194ed7971a908687c0d99d8944337b0ca85ea646d"),
]
#endif

let package = Package(name: "VoiceKit", platforms: [.iOS(.v17), .macOS(.v14)], products: products, dependencies: dependencies, targets: targets)
