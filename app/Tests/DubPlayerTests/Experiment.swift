import DubKit
import StandIn
import AppKit
import WebKit
import XCTest
@testable import DubPlayer

/// 調べもの用。結果を見たら消す。
@MainActor
final class Experiment: XCTestCase {
    private var server: StandIn!, stage: WebStage!, window: NSWindow!

    override func setUp() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        server = try StandIn()
        stage = WebStage(home: server.address)
        window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 1000, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = stage.webView
        window.orderFrontRegardless()
    }
    override func tearDown() async throws { stage.webView.stopLoading(); window.close(); server.stop() }

    private func js(_ code: String) async -> Any? {
        try? await stage.webView.callAsyncJavaScript("const video = document.querySelector('video'); \(code)", contentWorld: .page)
    }
    private func sleep(_ ms: Int) async { try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000) }
    private func look() async -> String {
        await js("""
            return JSON.stringify({ t: video.currentTime, paused: video.paused, ready: video.readyState, net: video.networkState, seeking: video.seeking,
              rate: video.playbackRate, muted: video.muted, vis: document.visibilityState, played: video.played.length })
            """) as? String ?? "?"
    }
    private func time() async -> Double { await js("return video.currentTime") as? Double ?? -1 }
    private func moves() async -> Bool { let a = await time(); await sleep(400); return await time() - a > 0.05 }

    private func remedies(_ name: String) async {
        print("STUCK \(name) \(await look())")
        for (label, code) in [("待つだけ", ""), ("play", "video.play().catch(() => {})"), ("rate", "video.playbackRate = 1.1; video.playbackRate = 1"),
                              ("pause→play", "video.pause(); video.play().catch(() => {})"), ("seek", "video.currentTime = video.currentTime + 0.01")] {
            _ = await js(code)
            await sleep(500)
            let ok = await moves()
            print("  \(label): \(ok ? "動いた" : "動かない") \(await look())")
            if ok { return }
        }
        _ = await js("video.pause()"); await sleep(150); _ = await js("video.play().catch(() => {})"); await sleep(500)
        print("  pause 待つ play: \(await moves() ? "動いた" : "動かない") \(await look())")
    }

    func testCombinations() async throws {
        stage.open(server.address.appending(path: "watch").appending(queryItems: [URLQueryItem(name: "v", value: "japanese001")]))
        await sleep(2500)
        print("始め \(await look())")
        var stuck = 0, all = 0
        for muted in [true, false] {
            for load in [0, 30, 80, 200] {
                for hold in [0, 20, 60, 150] {
                    _ = await js("video.pause(); video.muted = \(muted); video.src = '/video.mp4'; video.play().catch(() => {})")
                    if load > 0 { await sleep(load) }
                    _ = await js("video.pause()")
                    if hold > 0 { await sleep(hold) }
                    _ = await js("video.play().catch(() => {}); video.playbackRate = 1.3")
                    await sleep(450)
                    all += 1
                    if await !moves() { stuck += 1; await remedies("消音\(muted) 読込\(load) 停止\(hold)") }
                }
            }
        }
        print("組み合わせ \(all) 止まった \(stuck)")
    }

    func testFlow() async throws {
        let defaults = UserDefaults(suiteName: "koekae-experiment")!
        defaults.set(1.0, forKey: "speed")
        defaults.set(server.address.absoluteString, forKey: "voicevoxAddress")
        defaults.set("http://127.0.0.1:9", forKey: "aivisAddress")
        let controller = DubController(stage: stage, output: SilentOutput(), sampleOutput: SilentOutput(), defaults: defaults,
                                       cacheFolder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        controller.start()
        stage.open(server.address.appending(path: "watch").appending(queryItems: [URLQueryItem(name: "v", value: "japanese001")]))
        await sleep(3000)
        _ = await js("document.querySelector('nav a:nth-child(3)').click()")
        await sleep(3000)
        for n in 0..<14 {
            _ = await js(n % 2 == 0 ? "history.back()" : "history.forward()")
            await sleep(1800)
            let ok = await moves()
            print("\(n) \(ok ? "動く" : "止まった") \(controller.status) \(await look())")
            if !ok { await remedies("\(n)") }
        }
        print(controller.journal.text)
        controller.isOn = false
    }
}
