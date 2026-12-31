import Foundation

/// 声に映像を合わせるための計算。
///
/// 声の長さは元の話し声と違うため、映像の速さを1文ごとに変えて、画面と話の内容をそろえる。
enum Pacing {
    enum Move: Equatable {
        case rate(Double)
        case seek(Double)
    }

    static let rates = 0.25...4.0
    /// これより離れたら、速さでは追いつけないので映像を飛ばす (秒)
    static let farAway = 4.0

    /// 声の進み具合にあたる映像の時刻。
    static func expected(slot: ClosedRange<Double>, voice: Double, spoken: Double) -> Double {
        guard voice > 0 else { return slot.lowerBound }
        return slot.lowerBound + (slot.upperBound - slot.lowerBound) * min(1, max(0, spoken / voice))
    }

    /// 1文を読んでいる間の、映像の動かし方。
    /// - Parameters:
    ///   - slot: その文が話されている動画の範囲
    ///   - voice: 作った声の長さ
    ///   - spoken: 声をどこまで再生したか
    ///   - video: いまの映像の時刻
    static func follow(slot: ClosedRange<Double>, voice: Double, spoken: Double, video: Double) -> Move {
        guard voice > 0 else { return .rate(1) }
        let target = expected(slot: slot, voice: voice, spoken: spoken)
        let behind = target - video
        if abs(behind) > farAway { return .seek(target) }
        // ずれは2秒ほどかけて取り戻す
        let rate = (slot.upperBound - slot.lowerBound) / voice + behind * 0.6
        return .rate(min(rates.upperBound, max(rates.lowerBound, rate)))
    }
}
