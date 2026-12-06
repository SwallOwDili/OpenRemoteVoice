import Foundation

/// 解码遥控器的语音数据（Dialog DA14580 语音遥控器方案，固件 RC161 实测）。
///
/// 格式（用 1000 Hz 测试音核对过）：
/// - 16 kHz、单声道。每条语音报告 20 字节 = 53 个 3 比特码 + 1 个填充位，高位在前，每条报告从码的边界开始。
/// - 码是 4 比特 IMA ADPCM 去掉最低位：最高位是符号，后两位是幅度的高两位；解码时最低位按 1 补回。
///   步长调整表因此是 [-1, -1, +4, +8]。
/// - 编码器的状态跨报告连续，没有包头。
///
/// 重要限制：遥控器每秒产生约 6000 字节（300 条报告），而它和 Mac 的蓝牙链路每秒只送得过来约 100 条，
/// 其余被遥控器自己丢弃。所以解出来的是每 10 毫秒里约 3.3 毫秒的片段，不是连续的声音。
public struct RemoteVoiceDecoder {
    public static let sampleRate = 16_000
    public static let samplesPerReport = 53

    private var predictor = 0
    private var index = 0

    public init() {}

    private static let steps: [Int] = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118,
        130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060,
        1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484,
        7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
    ]
    private static let indexAdjust = [-1, -1, 4, 8]

    /// 解一条语音报告的载荷（不含报告号的 20 字节），返回 16 位采样。
    public mutating func decode(_ payload: some Collection<UInt8>) -> [Int16] {
        var out: [Int16] = []
        out.reserveCapacity(payload.count * 8 / 3)
        var acc = 0, bits = 0
        for byte in payload {
            acc = (acc << 8) | Int(byte); bits += 8
            while bits >= 3 {
                bits -= 3
                let code = (acc >> bits) & 7
                let mag = code & 3
                let step = Self.steps[index]
                var delta = (step >> 3) + (step >> 2)
                if mag & 2 != 0 { delta += step }
                if mag & 1 != 0 { delta += step >> 1 }
                predictor = max(-32768, min(32767, predictor + (code & 4 != 0 ? -delta : delta)))
                index = max(0, min(88, index + Self.indexAdjust[mag]))
                out.append(Int16(predictor))
            }
            acc &= (1 << bits) - 1
        }
        return out
    }
}
