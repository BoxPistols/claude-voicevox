import UIKit
import XCTest

/// 入れてから使うまでを、身代わりのページで確かめる。名前の順に動き、最初の試験で取得した声を、後の試験でも使う。
/// TEST_RUNNER_STANDINに身代わりのサーバーのアドレスを、TEST_RUNNER_SHOTSに画面の写真の置き場所を渡して動かす。
@MainActor final class PhoneTests: XCTestCase {
    private let app = XCUIApplication()
    private let environment = ProcessInfo.processInfo.environment
    /// 読んでいる文。読んでいる間だけ出る
    private var line: XCUIElement { app.buttons["line"] }

    override func setUp() async throws {
        continueAfterFailure = false
        if environment["NOWAIT"] != nil { _ = Self.withoutWaiting }
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    /// XCTestは、操作のたびにアプリが静かになるのを待つ。動画の再生中は静かにならず、1回に何分もかかるので、待たないようにする。
    /// 公開されていない仕組みなので、名前が変わったときは、待つ動きに戻るだけになる
    private static let withoutWaiting: Void = {
        let skip: @convention(block) (AnyObject, Bool, Bool) -> Void = { _, _, _ in }
        for name in ["waitForQuiescenceIncludingAnimationsIdle:", "waitForQuiescenceIncludingAnimationsIdle:isPreEvent:"] {
            guard let method = class_getInstanceMethod(NSClassFromString("XCUIApplicationProcess"), NSSelectorFromString(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(skip))
            print("待たない: \(name)")
        }
    }()

    // MARK: 試験

    /// 声のデータを取得して、動画を読み始める
    func test1FirstLaunch() {
        app.launch()
        let download = button("声のデータを取得")
        expect(download)
        shoot("1-welcome")
        download.tap()
        // 取得が終わると、動画のページが出る
        let video = app.webViews.links["Reactの新しいコンパイラーを試す"]
        expect(video, "isHittable == true", within: 240)
        shoot("2-home")
        video.tap()
        expect(line, isReading(from: 0), within: 60)
        shoot("3-reading")
    }

    /// 止めて、また読む。台本から、途中の文へ移る
    func test2Script() {
        app.launch()
        openVideo("japanese001")
        app.buttons["一時停止"].tap()
        expect(app.staticTexts["一時停止しています"])
        app.buttons["再生"].tap()
        expect(line)
        line.tap()
        let row = button("まず、npmで", in: app.collectionViews)
        expect(row)
        row.tap()
        // 確かめる間に、次の文へ進んでいることもある
        expect(app.collectionViews.buttons.matching(NSPredicate(format: "isSelected == true")).firstMatch, isReading(from: 3))
        shoot("4-script")
        closeSheet()
        expect(line, isReading(from: 3))
    }

    /// まだ取得していない声は、取得してから切り替わる。次に開いたときも、その声で読む
    func test3Voice() {
        app.launch()
        openVideo("japanese001")
        button("里石ユカ").tap()
        expect(app.sliders["高さ"])
        shoot("5-voice")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("青山龍星\n")
        let other = button("青山龍星", in: app.collectionViews)
        expect(other)
        other.tap()
        shoot("6-download")
        expect(other, "exists == true AND isSelected == true", within: 240)
        app.launch()
        expect(button("青山龍星"))
        openVideo("japanese001")
    }

    /// 英語から吹き替えられた動画は、元の英語の字幕を訳して読む
    func test4Dubbed() {
        app.launch()
        openVideo("dubbed00001")
        line.tap()
        expect(app.staticTexts["自動字幕（英語）をYouTubeが自動翻訳"])
    }

    /// ほかのアプリの「共有」から開く。Safariに身代わりのページを開き、動画のURLを共有する
    func test5Share() {
        app.launch()
        expect(app.webViews.links.firstMatch)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        safari.open(URL(string: environment["STANDIN"]! + "/watch?v=english0001")!)
        let share = safari.webViews.buttons["共有"]
        expect(share, in: safari)
        share.tap()
        let icon = safari.descendants(matching: .any).matching(NSPredicate(format: "label == '声替え'")).firstMatch
        expect(icon, in: safari)
        shoot("7-share")
        icon.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "声替えが開かない\n\(safari.debugDescription)")
        expect(line, within: 60)
        shoot("8-shared")
    }

    /// 動画のURLをコピーしてから開いたとき
    func test6Paste() {
        UIPasteboard.general.string = "https://youtu.be/japanese001?si=abc"
        app.launch()
        let paste = app.buttons.matching(NSPredicate(format: "label IN {'ペースト', 'Paste'}")).firstMatch
        expect(paste)
        shoot("9-copied")
        paste.tap()
        expect(line, within: 60)
        XCTAssertFalse(paste.exists, "貼り付けたら、ボタンは消える")
    }

    /// 文字を大きくしているとき
    func test7LargeText() {
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        expect(app.webViews.links.firstMatch)
        shoot("10-large-home")
        openVideo("japanese001")
        shoot("11-large-reading")
    }

    /// 明るさを変える。横向きでも使える
    func test8DarkAndLandscape() {
        app.launch()
        app.buttons["メニュー"].tap()
        let settings = app.buttons["設定"], dark = app.buttons["ダーク"]
        expect(settings)
        settings.tap()
        expect(dark)
        shoot("12-settings")
        dark.tap()
        shoot("13-dark-settings")
        closeSheet()
        openVideo("japanese001")
        shoot("14-dark")
        XCUIDevice.shared.orientation = .landscapeLeft
        openVideo("japanese001")
        shoot("15-landscape")
    }

    // MARK: 操作

    private func button(_ start: String, in place: XCUIElementQuery? = nil) -> XCUIElement {
        (place?.buttons ?? app.buttons).matching(NSPredicate(format: "label BEGINSWITH %@ OR label CONTAINS %@", start, ", \(start)")).firstMatch
    }

    /// 「koekae:動画のURL」で、ほかのアプリから開く
    private func openVideo(_ id: String) {
        XCUIDevice.shared.system.open(URL(string: "koekae:https://www.youtube.com/watch?v=\(id)")!)
        expect(line, "isHittable == true", within: 60)
    }

    /// 下から出した画面を閉じる
    private func closeSheet() { app.navigationBars.buttons["閉じる"].tap() }

    // MARK: 確かめる

    /// 台本の、その番号から後のどれかの文
    private func isReading(from first: Int) -> String {
        let script = ["今日は、React", "これまでは、useMemo", "コンパイラーを入れると", "まず、npm",
                      "次に、設定ファイル", "これで、キャッシュ", "実際に動かして", "ボタンを押しても"]
        return "exists == true AND (" + script[first...].map { "label CONTAINS '\($0)'" }.joined(separator: " OR ") + ")"
    }

    private func expect(_ element: XCUIElement, _ condition: String = "exists == true", within seconds: Double = 20, in shown: XCUIApplication? = nil,
                        file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: condition), object: element)
        guard XCTWaiter().wait(for: [expectation], timeout: seconds) != .completed else { return }
        shoot("failed-" + name.filter(\.isASCII).split(separator: " ").last!.dropLast())
        XCTFail("時間切れ: \(element) \(condition)\n\((shown ?? app).debugDescription)", file: file, line: line)
    }

    private func shoot(_ name: String) {
        guard let folder = environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
