import Foundation

/// 英単語の読みを推測して、カタカナで返す。
///
/// VOICEVOXのエンジンには同じ働きの部品 (kanalizer) があるが、アプリに組み込むVOICEVOX COREには無い。
/// 無いままだと「React」を「アールイーエーシーティー」と読むため、kanalizerの計算をここに移した。
public final class EnglishReader: Sendable {
    /// 学習済みのデータを読めないときはnil
    public static let shared = Bundle.module.url(forResource: "kanalizer", withExtension: "safetensors")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(Weights.init).flatMap(EnglishReader.init)

    private static let kana = Array("""
        ァアィイゥウェエォオカガキギクグケゲコゴサザシジスズセゼソゾタダチヂッツヅテデトドナニヌネ\
        ノハバパヒビピフブプヘベペホボポマミムメモャヤュユョヨラリルレロヮワヲンヴー
        """)
    private static let start = 0, end = 1, marks = 2 // 始まりと終わりの印の後に、文字が並ぶ
    private static let heads = 4

    private let letters, sounds: Matrix
    private let forward, backward, before, after: Recurrent
    private let merge, query, key, value, attended, choice: Linear
    private let mergeNorm, beforeNorm, attendedNorm, afterNorm: Norm

    private init?(_ weights: Weights) {
        func matrix(_ name: String) throws -> Matrix { try weights.matrix(name) }
        func linear(_ weight: String, _ bias: String) throws -> Linear {
            try Linear(weight: matrix(weight), bias: matrix(bias).values)
        }
        func norm(_ name: String) throws -> Norm {
            try Norm(weight: matrix(name + ".weight").values, bias: matrix(name + ".bias").values)
        }
        func recurrent(_ name: String) throws -> Recurrent {
            let parts = name.split(separator: "/"), suffix = "_l0" + (parts.count > 1 ? "_reverse" : "")
            return try Recurrent(input: linear("\(parts[0]).weight_ih\(suffix)", "\(parts[0]).bias_ih\(suffix)"),
                                 state: linear("\(parts[0]).weight_hh\(suffix)", "\(parts[0]).bias_hh\(suffix)"))
        }
        do {
            letters = try matrix("e_emb.weight")
            sounds = try matrix("k_emb.weight")
            forward = try recurrent("encoder")
            backward = try recurrent("encoder/reverse")
            mergeNorm = try norm("encoder_norm")
            merge = try linear("encoder_fc.0.weight", "encoder_fc.0.bias")
            before = try recurrent("pre_decoder")
            beforeNorm = try norm("pre_dec_norm")
            let projection = try linear("attn.in_proj_weight", "attn.in_proj_bias").split(into: 3)
            (query, key, value) = (projection[0], projection[1], projection[2])
            attended = try linear("attn.out_proj.weight", "attn.out_proj.bias")
            attendedNorm = try norm("attn_norm")
            after = try recurrent("post_decoder")
            afterNorm = try norm("post_dec_norm")
            choice = try linear("fc.weight", "fc.bias")
        } catch { return nil }
    }

    /// 英字だけの単語の読み。
    public func katakana(for word: String) -> String {
        let spelling = word.lowercased().utf8.filter { (97...122).contains($0) }.map { Int($0) - 97 + EnglishReader.marks }
        guard !spelling.isEmpty else { return "" }

        // 単語を前と後ろの両方から見て、文字ごとの特徴にする
        let input = ([EnglishReader.start] + spelling + [EnglishReader.end]).map { letters.row($0) }
        let ahead = forward.run(input), behind = Array(backward.run(input.reversed()).reversed())
        let features = zip(ahead, behind).map { merge(mergeNorm($0 + $1)).map(tanhf) }
        let keys = features.map { key($0) }, values = features.map { value($0) }

        var result = "", last = EnglishReader.start
        var first = [Float](repeating: 0, count: before.size), second = [Float](repeating: 0, count: after.size)
        for position in 0..<(spelling.count + 2) {
            first = before.step(sounds.row(last), first)
            let state = beforeNorm(first)
            let focus = attendedNorm(attend(state, keys, values))
            second = after.step(state + focus, second)
            var scores = choice(afterNorm(second))
            if position == 0 { scores[EnglishReader.end] = -.greatestFiniteMagnitude } // 何も読まずに終えない
            last = scores.indices.max { scores[$0] < scores[$1] }!
            guard last >= EnglishReader.marks else { break }
            result.append(EnglishReader.kana[last - EnglishReader.marks])
        }
        return result
    }

    /// 次の音を決めるために、単語のどの文字を見るか。
    private func attend(_ state: [Float], _ keys: [[Float]], _ values: [[Float]]) -> [Float] {
        let question = query(state), size = question.count / EnglishReader.heads
        var result = [Float](repeating: 0, count: question.count)
        for head in 0..<EnglishReader.heads {
            let range = head * size..<(head + 1) * size
            let scores = keys.map { dot(question[range], $0[range]) / Float(size).squareRoot() }
            let top = scores.max()!, weights = scores.map { expf($0 - top) }, total = weights.reduce(0, +)
            for (weight, value) in zip(weights, values) {
                for i in range { result[i] += weight / total * value[i] }
            }
        }
        return attended(result)
    }
}

// MARK: - 計算の部品

struct Matrix: Sendable {
    let columns: Int
    let values: [Float]
    func row(_ index: Int) -> [Float] { Array(values[index * columns..<(index + 1) * columns]) }
}

private struct Linear: Sendable {
    let weight: Matrix
    let bias: [Float]

    func callAsFunction(_ input: [Float]) -> [Float] {
        bias.indices.map { bias[$0] + dot(weight.values[$0 * weight.columns..<($0 + 1) * weight.columns], input[...]) }
    }

    func split(into count: Int) -> [Linear] {
        let rows = bias.count / count
        return (0..<count).map { part in
            let range = part * rows..<(part + 1) * rows
            return Linear(weight: Matrix(columns: weight.columns, values: Array(weight.values[range.lowerBound * weight.columns..<range.upperBound * weight.columns])),
                          bias: Array(bias[range]))
        }
    }
}

private struct Norm: Sendable {
    let weight, bias: [Float]

    func callAsFunction(_ input: [Float]) -> [Float] {
        let mean = input.reduce(0, +) / Float(input.count)
        let variance = input.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(input.count)
        let deviation = (variance + 1e-5).squareRoot()
        return input.indices.map { (input[$0] - mean) / deviation * weight[$0] + bias[$0] }
    }
}

/// GRU。1つ前までの状態と新しい入力から、次の状態を作る。
private struct Recurrent: Sendable {
    let input, state: Linear
    var size: Int { state.weight.columns }

    func step(_ x: [Float], _ previous: [Float]) -> [Float] {
        let a = input(x), b = state(previous), size = size
        func sigmoid(_ x: Float) -> Float { 1 / (1 + expf(-x)) }
        return (0..<size).map { i in
            let reset = sigmoid(a[i] + b[i]), keep = sigmoid(a[size + i] + b[size + i])
            let new = tanhf(a[2 * size + i] + reset * b[2 * size + i])
            return (1 - keep) * new + keep * previous[i]
        }
    }

    func run(_ inputs: [[Float]]) -> [[Float]] {
        var state = [Float](repeating: 0, count: size)
        return inputs.map {
            state = step($0, state)
            return state
        }
    }
}

private func dot(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float {
    a.withUnsafeBytes { a in
        b.withUnsafeBytes { b in
            // どの行も8の倍数の長さなので、8つずつ掛ける
            var sum = SIMD8<Float>(repeating: 0)
            for i in stride(from: 0, to: a.count, by: 32) {
                sum += a.loadUnaligned(fromByteOffset: i, as: SIMD8<Float>.self) * b.loadUnaligned(fromByteOffset: i, as: SIMD8<Float>.self)
            }
            return sum.sum()
        }
    }
}

/// 学習済みのデータ。safetensors形式で、数は16ビットの小数で入っている。
struct Weights {
    private struct Broken: Error {}
    private struct Entry: Decodable {
        var dtype: String
        var shape: [Int]
        var data_offsets: [Int]
    }
    private let entries: [String: Entry]
    private let body: Data

    init?(_ data: Data) {
        guard data.count > 8 else { return nil }
        let length = data.prefix(8).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length < data.count - 8,
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data.dropFirst(8).prefix(length)) else { return nil }
        self.entries = entries
        body = Data(data.dropFirst(8 + length))
    }

    func matrix(_ name: String) throws -> Matrix {
        guard let entry = entries[name], entry.dtype == "F16", let columns = entry.shape.last, entry.data_offsets.count == 2,
              entry.data_offsets[0] <= entry.data_offsets[1], entry.data_offsets[1] <= body.count,
              entry.data_offsets[1] - entry.data_offsets[0] == entry.shape.reduce(2, *) else { throw Broken() }
        let values = body.withUnsafeBytes { bytes in
            stride(from: entry.data_offsets[0], to: entry.data_offsets[1], by: 2)
                .map { float(half: UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: UInt16.self))) }
        }
        return Matrix(columns: columns, values: values)
    }
}

/// 16ビットの小数をふつうの小数に直す。Float16型は、IntelのMacのシミュレーターでは使えない。
func float(half bits: UInt16) -> Float {
    let exponent = Int(bits >> 10 & 0x1F), fraction = Float(bits & 0x3FF) / 1024
    let size = exponent == 0 ? fraction * 0x1p-14 : Float(sign: .plus, exponent: exponent - 15, significand: 1 + fraction)
    return bits & 0x8000 == 0 ? size : -size
}
