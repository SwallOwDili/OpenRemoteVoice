import Foundation

/// 把一次"按住说话"期间收到的语音报告拼成一段可以送去识别的音频。只在内存里，不写盘。
///
/// 两种拼法，按收到的完整度自动选：
/// - 完整（收到的采样够这段时长的九成）：首尾直接相接。打开"语音完整传输"（系统蓝牙的 LE.AllowAllConnectionParameterUpdates）后是这种。
///   报告每 15 毫秒成批到达，到达时间有抖动，这时再按到达时间摆放会在连续的声音里插进很多小段静音。
/// - 残缺（遥控器丢掉了大部分，默认的系统设置下只收到约三分之一）：片段按到达时间原样摆放，中间丢掉的部分留成静音。
///   这是实测出来的：不要补空隙、不要在片段两端做淡入淡出——两种都试过，识别结果明显变差。
public struct RemoteVoiceRecording {
    private var decoder = RemoteVoiceDecoder()
    private var fragments: [(time: Double, samples: [Float])] = []
    private var hpY: Float = 0, hpX: Float = 0

    public init() {}

    public var isEmpty: Bool { fragments.isEmpty }
    /// 从第一条到最后一条报告的时长（秒）。
    public var duration: Double { fragments.isEmpty ? 0 : fragments.last!.time - fragments[0].time + 0.01 }

    /// 加入一条语音报告的载荷（不含报告号）。time 是到达时间（秒，任意起点，单调即可）。
    public mutating func append(payload: some Collection<UInt8>, time: Double) {
        // 去掉直流漂移（一阶高通，跨报告连续）
        let out = decoder.decode(payload).map { s -> Float in
            let x = Float(s)
            hpY = x - hpX + 0.97 * hpY
            hpX = x
            return hpY
        }
        fragments.append((time, out))
    }

    /// 收到的采样数占"从第一条到最后一条报告"这段时长的比例（0～1）。只是个数字，可以写日志。
    public var completeness: Double {
        guard duration > 0 else { return 0 }
        let got = fragments.reduce(0) { $0 + $1.samples.count }
        return min(1, Double(got) / (duration * Double(RemoteVoiceDecoder.sampleRate)))
    }

    /// 16 kHz 单声道 16 位的采样。maxSeconds 之后的部分截掉。
    public func samples(maxSeconds: Double = 60) -> [Int16] {
        guard let t0 = fragments.first?.time else { return [] }
        let rate = Double(RemoteVoiceDecoder.sampleRate)
        let continuous = completeness >= 0.9
        let got = fragments.reduce(0) { $0 + $1.samples.count }
        let total = min(Int(maxSeconds * rate), continuous ? got : Int(min(duration, maxSeconds) * rate) + 400)
        // 归一化：取第 50 大的幅度当峰值，避免个别毛刺把整体压小
        let mags = fragments.flatMap { $0.samples.map(abs) }.sorted(by: >)
        let peak = mags.isEmpty ? 1 : max(mags[min(49, mags.count - 1)], 1)
        let gain = 14000 / peak
        var buf = [Int16](repeating: 0, count: total)
        var end = 0
        for f in fragments {
            let pos = continuous ? end : max(end, Int((f.time - t0) * rate))
            for (i, v) in f.samples.enumerated() where pos + i < total {
                buf[pos + i] = Int16(max(-32767, min(32767, v * gain)))
            }
            end = pos + f.samples.count
        }
        return buf
    }

    /// WAV 文件内容（内存里）。
    public func wavData(maxSeconds: Double = 60) -> Data {
        let s = samples(maxSeconds: maxSeconds)
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let rate = UInt32(RemoteVoiceDecoder.sampleRate)
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + s.count * 2)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(s.count * 2))
        for v in s { u16(UInt16(bitPattern: v)) }
        return d
    }
}
