import AVFoundation
import CoreAudio
import IOKit
import RemoteKit

/// 用 Mac 自己的麦克风"按住说话"：录到的声音只在内存里，转成 16 kHz 单声道 16 位，松开后拼成 WAV 送去识别，然后丢弃。
/// 给没有麦克风的键用（遥控器只有按住语音键才开它自己的麦克风）。
final class MicRecorder {
    enum Permission { case granted, denied, asking }

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(RemoteVoiceDecoder.sampleRate), channels: 1, interleaved: true)!
    private var samples: [Int16] = []
    private let lock = NSLock()
    private(set) var isRecording = false
    private var started = CFAbsoluteTimeGetCurrent()

    /// 麦克风权限。还没问过就弹系统的授权框，这次先不录（用户点了允许，下次按住就能录）。
    static func permission() -> Permission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { _ in }; return .asking
        default: return .denied
        }
    }

    /// MacBook 合上盖子时系统会从硬件上断开内置麦克风（防偷录），这时录不到任何声音。
    /// 返回 true：盖子合着，而且当前输入设备是内置麦克风。接了外接麦克风并选为输入时不算。
    static func builtInMicBlockedByLid() -> Bool {
        lidClosed() && defaultInputIsBuiltIn()
    }

    static func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let v = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (v as? Bool) ?? false
    }

    static func defaultInputIsBuiltIn() -> Bool {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr, dev != 0 else { return false }
        var transport = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyTransportType
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &transport) == noErr else { return false }
        return transport == kAudioDeviceTransportTypeBuiltIn
    }

    /// 开始录。level：每一小段的响度（0～1），在主线程回调，给浮窗画波形用。返回 nil 表示开始了，否则是原因。
    func start(level: @escaping (Float) -> Void) -> String? {
        guard !isRecording else { return nil }
        lock.lock(); samples.removeAll(); lock.unlock()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else { return "没有可用的麦克风" }
        converter = AVAudioConverter(from: inFormat, to: format)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
            guard let self, let converter = self.converter else { return }
            let cap = AVAudioFrameCount(Double(buffer.frameLength) * self.format.sampleRate / inFormat.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: cap) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buffer
            }
            guard let p = out.int16ChannelData?[0], out.frameLength > 0 else { return }
            let chunk = Array(UnsafeBufferPointer(start: p, count: Int(out.frameLength)))
            self.lock.lock(); self.samples.append(contentsOf: chunk); self.lock.unlock()
            let rms = (chunk.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(chunk.count)).squareRoot()
            DispatchQueue.main.async { level(Float(min(1, rms / 3000))) }
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return "麦克风打不开：\(error.localizedDescription)"
        }
        started = CFAbsoluteTimeGetCurrent()
        isRecording = true
        return nil
    }

    /// 停止录音，返回录了多久（秒）和 WAV 内容（没录到声音时为 nil）。
    func stop() -> (seconds: Double, wav: Data?) {
        guard isRecording else { return (0, nil) }
        isRecording = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        let seconds = CFAbsoluteTimeGetCurrent() - started
        lock.lock(); let s = samples; samples.removeAll(); lock.unlock()
        guard !s.isEmpty else { return (seconds, nil) }
        // 和遥控器那边一样归一化：取第 50 大的幅度当峰值，避免个别毛刺把整体压小。
        let mags = s.map { abs(Int($0)) }.sorted(by: >)
        let peak = max(mags[min(49, mags.count - 1)], 1)
        let gain = min(8.0, 14000.0 / Double(peak))
        return (seconds, Self.wav(s.map { Int16(max(-32767, min(32767, Double($0) * gain))) }))
    }

    private static func wav(_ s: [Int16]) -> Data {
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
