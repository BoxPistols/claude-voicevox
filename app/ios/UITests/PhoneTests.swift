import UIKit
import XCTest

/// 入れてから使うまでを、身代わりのページで通す。
/// TEST_RUNNER_STANDINに身代わりのサーバーのアドレスを、TEST_RUNNER_SHOTSに画面の写真の置き場所を渡して動かす。
@MainActor final class PhoneTests: XCTestCase {
    private let app = XCUIApplication()
    private let environment = ProcessInfo.processInfo.environment
    /// 読んでいる文
    private var line: XCUIElement { app.buttons["line"] }

    override func setUp() async throws {
        continueAfterFailure = false
        if environment["NOWAIT"] != nil { _ = Self.withoutWaiting }
    }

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

    private func shoot(_ name: String) {
        guard let folder = environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    private func expect(_ element: XCUIElement, _ condition: String = "exists == true", within seconds: Double = 20, in shown: XCUIApplication? = nil,
                        file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: condition), object: element)
        guard XCTWaiter().wait(for: [expectation], timeout: seconds) != .completed else { return }
        shoot("failed")
        XCTFail("時間切れ: \(element) \(condition)\n\((shown ?? app).debugDescription)", file: file, line: line)
    }

    private func button(_ start: String, in place: XCUIElementQuery? = nil) -> XCUIElement {
        (place?.buttons ?? app.buttons).matching(NSPredicate(format: "label BEGINSWITH %@ OR label CONTAINS %@", start, ", \(start)")).firstMatch
    }

    /// 「koekae:動画のURL」で、ほかのアプリから開く
    private func openVideo(_ id: String) {
        XCUIDevice.shared.system.open(URL(string: "koekae:https://www.youtube.com/watch?v=\(id)")!)
        expect(line, "isHittable == true", within: 60)
    }

    func test1FromTheFirstLaunch() {
        app.launch()
        let download = button("声のデータを取得")
        expect(download)
        shoot("1-welcome")
        download.tap()
        // 取得が終わると、動画のページが出る
        let video = app.webViews.links["Reactの新しいコンパイラーを試す"]
        expect(video, "isHittable == true", within: 240)
        shoot("2-home")

        // 読む
        video.tap()
        expect(line, within: 60)
        XCTAssertTrue(line.label.hasPrefix("今日は、Reactの"), "最初の文から読む: \(line.label)")
        shoot("3-reading")

        // 台本から、途中の文へ移る
        line.tap()
        let row = button("まず、npmで", in: app.collectionViews)
        expect(row)
        row.tap()
        expect(row, "isSelected == true")
        shoot("4-script")
        app.buttons["閉じる"].tap()
        expect(line, "label CONTAINS 'npm'")

        // 声を変える。取得していない声は、取得してから切り替わる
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
        expect(other, "isSelected == true", within: 240)
        app.buttons["閉じる"].tap()
        expect(button("青山龍星"))
        openVideo("japanese001")

        // 明るさを変える
        app.buttons["メニュー"].tap()
        app.buttons["設定"].tap()
        expect(app.buttons["ダーク"])
        shoot("7-settings")
        app.buttons["ダーク"].tap()
        shoot("8-dark-settings")
        app.buttons["閉じる"].tap()
        openVideo("japanese001")
        shoot("9-dark")
        XCUIDevice.shared.orientation = .landscapeLeft
        openVideo("japanese001")
        shoot("10-landscape")
        XCUIDevice.shared.orientation = .portrait
    }

    func test2TranslatesForeignVideos() {
        app.launch()
        expect(app.webViews.links.firstMatch)
        openVideo("dubbed00001")
        line.tap()
        expect(app.staticTexts["自動字幕（英語）をYouTubeが自動翻訳"])
    }

    /// ほかのアプリの「共有」から開く。Safariに身代わりのページを開き、動画のURLを共有する
    func test3OpensSharedVideos() {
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
        shoot("11-share")
        icon.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "声替えが開かない\n\(safari.debugDescription)")
        expect(line, within: 60)
        shoot("12-shared")
    }

    /// 動画のURLをコピーしてから開いたとき
    func test4PastesCopiedLinks() {
        UIPasteboard.general.string = "https://youtu.be/japanese001?si=abc"
        app.launch()
        let paste = app.buttons.matching(NSPredicate(format: "label IN {'ペースト', 'Paste'}")).firstMatch
        expect(paste)
        shoot("13-copied")
        paste.tap()
        expect(line, within: 60)
        XCTAssertFalse(paste.exists, "貼り付けたら、ボタンは消える")
    }

    /// 文字を大きくしているとき
    func test5LargeText() {
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        let video = app.webViews.links["Reactの新しいコンパイラーを試す"]
        expect(video, "isHittable == true")
        shoot("14-large-home")
        video.tap()
        expect(line, within: 60)
        shoot("15-large-reading")
    }
}
