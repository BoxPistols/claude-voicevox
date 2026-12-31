import AppKit
import StandIn
import WebKit
import XCTest
@testable import DubPlayer

/// 隠れたときに映像が止まる条件を調べる (後で消す)
@MainActor final class Experiment: XCTestCase {
    func testHiddenByLeavingTheScreen() async throws { try await probe(cover: false) }
    func testHiddenByAnotherWindow() async throws { try await probe(cover: true) }

    private func probe(cover: Bool) async throws {
        let server = try StandIn()
        defer { server.stop() }
        for plain in [false, true] {
            for sound in ["muted", "quiet", "normal"] {
                let stage = WebStage(home: server.address)
                let web = stage.webView
                web.configuration.userContentController.addUserScript(WKUserScript(
                    source: "window.plain = \(plain)", injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
                let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 800, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = web
                window.orderFrontRegardless()
                stage.open(server.address.appending(path: "watch").appending(queryItems: [URLQueryItem(name: "v", value: "japanese001")]))
                func run(_ code: String) async -> Any? {
                    try? await web.callAsyncJavaScript("const video = document.querySelector('video'); \(code)", contentWorld: .page)
                }
                func time() async -> Double { await run("return video.currentTime") as? Double ?? -1 }
                func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
                let end = Date() + 12
                while await time() < 0.5, Date() < end { await pause(0.1) }
                _ = await run("""
                    window.notes = []
                    for (const name of ['pause', 'play', 'playing', 'waiting', 'stalled', 'suspend', 'emptied'])
                      video.addEventListener(name, () => notes.push(`${name}@${Math.round(performance.now())} ${document.visibilityState} t=${video.currentTime.toFixed(2)}`))
                    document.addEventListener('visibilitychange', () => notes.push(`見え方 ${document.visibilityState}@${Math.round(performance.now())}`))
                    if ('\(sound)' === 'muted') video.muted = true
                    if ('\(sound)' === 'quiet') video.volume = 0.001
                    """)
                await pause(1)
                var other: NSWindow?
                if cover {
                    other = NSWindow(contentRect: NSScreen.main!.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    other?.isReleasedWhenClosed = false
                    other?.backgroundColor = .black
                    other?.level = .screenSaver
                    other?.orderFrontRegardless()
                } else {
                    window.orderOut(nil)
                }
                await pause(0.5)
                let before = await time()
                await pause(3)
                let hidden = await time() - before
                let state = await run("return `${document.visibilityState} 停止=${video.paused} 準備=${video.readyState}`") as? String ?? "?"
                await stage.setPlaying(true)
                await pause(0.5)
                let again = await time()
                await pause(2)
                let resumed = await time() - again
                other?.close()
                window.orderFrontRegardless()
                await pause(0.5)
                let shown = await time()
                await pause(1)
                let visible = await time() - shown
                let notes = await run("return notes.join(' / ')") as? String ?? "?"
                print("RESULT 隠し方=\(cover ? "別の窓" : "画面から外す") 渡し方=\(plain ? "1つ" : "小分け") 音=\(sound) 隠れた3秒で\(String(format: "%.2f", hidden)) [\(state)] 再生を頼んだ2秒で\(String(format: "%.2f", resumed)) 戻した1秒で\(String(format: "%.2f", visible)) :: \(notes)")
                window.close()
            }
        }
    }
}
