import DubKit
import Foundation

/// DeepLのAPIキー。`vv yt`と同じく、キーチェーンの「vv-deepl」に置く。どちらかで登録すれば両方で使える。
enum DeepLKey {
    static func read() async -> String? {
        await security(["find-generic-password", "-s", "vv-deepl", "-w"])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// 使えるキーかを確かめてから登録する。
    static func save(_ text: String) async throws {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.range(of: "^[A-Za-z0-9:_-]{10,}$", options: .regularExpression) != nil else {
            throw Problem("DeepLのAPIキーの形ではありません。前後の文字まで選んでいないか確かめてください")
        }
        _ = try await DeepL(key: key).usage()
        // 引数で渡すと、動いている間はほかのプログラムからも見えるため、標準入力で渡す
        let command = "add-generic-password -U -a \"\(NSUserName())\" -s vv-deepl -w \"\(key)\"\n"
        guard await security(["-i"], input: command) != nil, await read() == key else {
            throw Problem("キーチェーンに保存できませんでした")
        }
    }

    static func delete() async {
        _ = await security(["delete-generic-password", "-s", "vv-deepl"])
    }

    /// 成功したときだけ、出力を返す。
    private static func security(_ arguments: [String], input: String? = nil) async -> String? {
        await Task.detached {
            let process = Process(), output = Pipe(), standardInput = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = standardInput
            guard (try? process.run()) != nil else { return nil }
            standardInput.fileHandleForWriting.write(Data((input ?? "").utf8))
            standardInput.fileHandleForWriting.closeFile()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
        }.value
    }
}
