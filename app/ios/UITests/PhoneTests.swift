import UIKit
import XCTest

/// 入れてから使うまでを、身代わりのページで確かめる。名前の順に動き、最初の試験で取得した声を、後の試験でも使う。
/// TEST_RUNNER_STANDINに身代わりのサーバーのアドレスを、TEST_RUNNER_SHOTSに画面の写真の置き場所を渡して動かす。
@MainActor final class PhoneTests: XCTestCase {
    private let app = XCUIApplication()
    private let environment = ProcessInfo.processInfo.environment
    /// 読んでいる文。読んでいる間だけ出る
    private var line: XCUIElement { app.buttons["line"] }
    /// 最初の画面の見出し。声のデータがまだ無いときだけ出る
    private var firstVoice: XCUIElement { app.staticTexts["最初に取得する声"] }

    override func setUp() async throws { continueAfterFailure = false }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    // MARK: 試験

    /// 声のデータを取得して、動画を読み始める
    func test1FirstLaunch() {
        app.launch()
        let download = button("声のデータを取得")
        expect(download)
        shoot("1-welcome")
        getVoice()
        let video = app.webViews.links["Reactの新しいコンパイラーを試す"]
        expect(video)
        shoot("2-home")
        video.tap()
        expect(reading(from: 0))
        shoot("3-reading")
    }

    /// 止めて、また読む。台本から、途中の文へ移る
    func test2Script() {
        launch()
        openVideo("japanese001")
        pause()
        app.buttons["再生"].tap()
        expect(line)
        pause() // 止めておけば、押した文へ移ったのか、読み進めて着いたのかが分かる
        choose("台本")
        let row = button("まず、npmで", in: app.collectionViews)
        expect(row)
        row.tap() // 止まっていても、押した文から読み始める
        expect(reading(from: 3, in: app.collectionViews, "isSelected == true"))
        shoot("4-script")
        closeSheet()
        expect(reading(from: 3))
    }

    /// まだ取得していない声は、取得してから切り替わる。次に開いたときも、その声で読む
    func test3Voice() {
        launch()
        openVideo("japanese001")
        button("里石ユカ").tap()
        expect(app.sliders["高さ"])
        choose("Aに保存", from: "保存", after: 8) // ここでも、読んでいる間に文が進んでも押せる
        expect(button("A 里石ユカ"), "isSelected == true")
        shoot("5-voice")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("青山龍星\n")
        let other = button("青山龍星", in: app.collectionViews)
        expect(other)
        other.tap()
        shoot("6-download")
        expect(other, "exists == true AND isSelected == true", within: 240)
        launch()
        expect(button("青山龍星"))
        openVideo("japanese001")
        // 保存した声には、動画を見たまま、メニューから替えられる
        app.buttons["メニュー"].tap()
        let saved = button("A 里石ユカ")
        expect(saved)
        shoot("6-saved")
        saved.tap()
        expect(button("里石ユカ"))
        expect(line)
    }

    /// 英語から吹き替えられた動画は、元の英語の字幕を訳して読む
    func test4Dubbed() {
        launch()
        openVideo("dubbed00001")
        choose("台本", after: 8) // 読んでいる間は、メニューを開いたまま文が進んでも押せる
        expect(app.staticTexts["自動字幕（英語）をYouTubeが自動翻訳"])
    }

    /// ほかのアプリの「共有」から開く。Safariに身代わりのページを開き、動画のURLを共有する
    func test5Share() {
        launch()
        expect(app.webViews.links.firstMatch)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        let share = safari.webViews.buttons["共有"]
        // 初めて起動したSafariは、渡したURLを開かずに、最初の画面のままになることがある。出るまで渡し直す
        for _ in 0..<4 where !share.exists {
            safari.open(URL(string: environment["STANDIN"]! + "/watch?v=english0001")!)
            _ = share.waitForExistence(timeout: 45)
        }
        expect(share, in: safari)
        share.tap()
        let icon = safari.descendants(matching: .any).matching(NSPredicate(format: "label == '声替え'")).firstMatch
        expect(icon, in: safari)
        shoot("7-share")
        icon.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 120), "声替えが開かない\n\(safari.debugDescription)")
        expect(line)
        shoot("8-shared")
        choose("台本")
        expect(app.staticTexts["自動字幕（英語）をYouTubeが自動翻訳"]) // 共有した動画が開いている
    }

    /// 動画のURLをコピーしてから開いたとき
    func test6Paste() {
        UIPasteboard.general.string = "https://youtu.be/japanese001?si=abc"
        launch()
        let paste = app.buttons.matching(NSPredicate(format: "label IN {'ペースト', 'Paste'}")).firstMatch
        expect(paste)
        shoot("9-copied")
        paste.tap()
        expect(line)
        XCTAssertFalse(paste.exists, "貼り付けたら、ボタンは消える")
    }

    /// 文字を大きくしているとき
    func test7LargeText() {
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        launch()
        expect(app.webViews.links.firstMatch)
        shoot("10-large-home")
        openVideo("japanese001")
        shoot("11-large-reading")
    }

    /// 明るさを変える。横向きでも使える
    func test8DarkAndLandscape() {
        launch()
        choose("設定")
        let dark = app.buttons["ダーク"]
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

    /// 開く。前の試験で声のデータを取得できていなければ、ここで取得する
    private func launch() {
        app.launch()
        if firstVoice.exists { getVoice() }
    }

    /// 最初の画面で、声のデータを取得する。終わると、動画のページが出る
    private func getVoice() {
        button("声のデータを取得").tap()
        expect(firstVoice, "exists == false", within: 240)
    }

    private func button(_ text: String, in place: XCUIElementQuery? = nil) -> XCUIElement {
        (place?.buttons ?? app.buttons).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func pause() {
        app.buttons["一時停止"].tap()
        expect(app.staticTexts["一時停止しています"])
    }

    /// メニューから選ぶ。秒数を渡すと、その間は開いたままにして、項目の位置を読めるかを記録に残す
    private func choose(_ name: String, from menu: String = "メニュー", after seconds: Double = 0) {
        app.buttons[menu].tap()
        let item = app.buttons[name]
        expect(item)
        var looks = 0, misses = 0
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            looks += 1
            if !item.exists || item.frame.isInfinite || item.frame.isEmpty { misses += 1 }
            Thread.sleep(forTimeInterval: 0.2)
        }
        if looks > 0 { FileHandle.standardError.write(Data("メニュー: 「\(name)」を\(looks)回見て、項目の位置を読めないのは\(misses)回\n".utf8)) }
        item.tap()
    }

    /// 「koekae:動画のURL」で、ほかのアプリから開く
    private func openVideo(_ id: String) {
        XCUIDevice.shared.system.open(URL(string: "koekae:https://www.youtube.com/watch?v=\(id)")!)
        expect(line)
    }

    /// 下から出した画面を閉じる
    private func closeSheet() { app.navigationBars.buttons["閉じる"].tap() }

    // MARK: 確かめる

    /// 身代わりの動画の、何番目かより後の文を読んでいる行。確かめる間にも次の文へ進むので、どれか1つに当たればよい。
    /// 文ごとに調べると、そのたびに画面を読み直して何秒もかかるので、1度で調べる
    private func reading(from first: Int, in place: XCUIElementQuery? = nil, _ mark: String = "identifier == 'line'") -> XCUIElement {
        let script = ["今日は、React", "これまでは、useMemo", "コンパイラーを入れると", "まず、npm", "次に、設定ファイル", "これで、キャッシュ", "実際に動かして", "ボタンを押しても"]
        let lines = script[first...].map { "label CONTAINS '\($0)'" }.joined(separator: " OR ")
        return (place?.buttons ?? app.buttons).matching(NSPredicate(format: "\(mark) AND (\(lines))")).firstMatch
    }

    /// 混んでいる機械では、最初のページが出るだけで40秒かかることがある。余裕を持って待つ
    private func expect(_ element: XCUIElement, _ condition: String = "exists == true", within seconds: Double = 120, in shown: XCUIApplication? = nil,
                        file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: condition), object: element), began = Date()
        let result = XCTWaiter().wait(for: [expectation], timeout: seconds), took = Int(Date().timeIntervalSince(began))
        // 待つ時間に余裕があるかを、記録で見られるようにする
        if took > 20 { FileHandle.standardError.write(Data("待ち: \(took)秒 \(element)\n".utf8)) }
        guard result != .completed else { return }
        shoot("failed-" + name.filter(\.isASCII).split(separator: " ").last!.dropLast())
        XCTFail("時間切れ: \(element) \(condition)\n\((shown ?? app).debugDescription)", file: file, line: line)
    }

    private func shoot(_ name: String) {
        guard let folder = environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
