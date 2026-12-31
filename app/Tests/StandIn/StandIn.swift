import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 身代わりのサーバー (server.py) を動かす。
public final class StandIn {
    public struct CouldNotStart: Error {}

    public let address: URL

    #if os(iOS)
    /// iPhoneの中では動かせないので、Macで動かしてあるものを使う。「TEST_RUNNER_STANDIN=http://127.0.0.1:8765」で伝える
    public init() throws {
        guard let address = ProcessInfo.processInfo.environment["STANDIN"].flatMap(URL.init(string:)) else { throw CouldNotStart() }
        self.address = address
    }

    public func stop() {}
    #else
    private let process = Process()

    public init() throws {
        let script = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().appendingPathComponent("server.py")
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", script.path]
        process.standardOutput = output
        try process.run()
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        guard let port = Int(line.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw CouldNotStart() }
        address = URL(string: "http://127.0.0.1:\(port)")!
    }

    public func stop() { process.terminate() }
    #endif

    /// 受け取った要求の記録
    public func requests(_ path: String) async throws -> [[String: Any]] {
        let (data, _) = try await URLSession.shared.data(from: address.appendingPathComponent("log"))
        return (try JSONSerialization.jsonObject(with: data) as! [[String: Any]]).filter { $0["path"] as? String == path }
    }
}
