import AudioToolbox
import CoreAudio
import Foundation

/// 把遥控器的声音实时送进一个虚拟麦克风（BlackHole），让豆包输入法这类只会从"麦克风"录音的程序也能听到遥控器。
///
/// BlackHole 是一个虚拟声卡：往它的输出里放的声音，会原样出现在它的输入（麦克风）里。
/// 按住语音键时：把系统的默认输入临时切到 BlackHole → 遥控器每来一包声音就解出来写进 BlackHole 的输出 → 松开后切回原来的默认输入。
/// 声音只在内存的一个小环形缓冲里过一下，不写盘、不进日志。
final class RemoteMic {
    static let shared = RemoteMic()

    /// 找 BlackHole 的设备（名字里带 BlackHole，既能输出又能输入）。
    static func loopbackDevice() -> AudioDeviceID? {
        devices().first { dev in
            (name(dev) ?? "").localizedCaseInsensitiveContains("BlackHole") && channels(dev, input: true) > 0 && channels(dev, input: false) > 0
        }
    }
    static var isAvailable: Bool { loopbackDevice() != nil }

    private(set) var isRunning = false
    private var unit: AudioUnit?
    private var savedInputUID: String?
    private let savedKey = "remoteMicSavedInputUID"

    // 环形缓冲：遥控器线程写，声卡线程读。16 kHz 单声道 Float，最多 2 秒。
    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: 32_000)
    private var readPos = 0, count = 0
    // 去直流（和识别用的录音一样的一阶高通）
    private var hpX: Float = 0, hpY: Float = 0
    // 只是几个数字，用来在日志里看声音到底送没送进去：收到多少采样、声卡取走多少、最大幅度、取的时候缺了多少。
    /// 缓冲：攒够 primeFrames 再开始放，放空了就停下重新攒（遥控器的包成批、有抖动地到，边到边放会碎成一截一截）。
    private let primeFrames = 2_400                      // 0.15 秒
    private var primed = false
    /// 松开了：剩下的不再攒，有多少放多少。
    private var draining = false
    private var statIn = 0, statOut = 0, statPeak: Float = 0, statShort = 0, statCalls = 0

    /// 返回 nil 表示已开始。
    func start() -> String? {
        guard !isRunning else { return nil }
        guard let dev = Self.loopbackDevice() else { return "没有安装虚拟麦克风 BlackHole" }
        lock.lock(); readPos = 0; count = 0; hpX = 0; hpY = 0; statIn = 0; statOut = 0; statPeak = 0; statShort = 0; statCalls = 0; primed = false; draining = false; lock.unlock()
        if let problem = openUnit(dev) { return problem }
        // 记下原来的默认输入，存一份到偏好设置：万一 App 中途退出，下次启动时能切回去。
        if let cur = Self.defaultInput(), cur != dev {
            savedInputUID = Self.uid(cur)
            UserDefaults.standard.set(savedInputUID, forKey: savedKey)
        }
        Self.setDefaultInput(dev)
        isRunning = true
        return nil
    }

    /// 写入一包遥控器的声音（16 kHz）。
    func push(_ pcm: [Int16]) {
        guard isRunning else { return }
        lock.lock(); defer { lock.unlock() }
        for s in pcm {
            let x = Float(s)
            hpY = x - hpX + 0.97 * hpY
            hpX = x
            // 遥控器的声音偏小，放大 3 倍（约 +10 dB），大声的部分用 tanh 柔和地压住，不硬削顶。
            // 放大 6 倍试过：峰值顶到 1.00，削顶失真。
            let v = tanhf(hpY * 3 / 32768)
            statIn += 1; statPeak = max(statPeak, abs(v))
            ring[(readPos + count) % ring.count] = v
            if count < ring.count { count += 1 } else { readPos = (readPos + 1) % ring.count }
        }
    }

    /// 松开语音键时调用：缓冲里剩的声音照常放完。
    func finish() {
        lock.lock(); draining = true; lock.unlock()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let unit { AudioOutputUnitStop(unit); AudioComponentInstanceDispose(unit) }
        unit = nil
        lock.lock()
        Log.write(String(format: "虚拟麦克风：收到 %d 个采样（%.1f 秒），声卡取走 %d 个（取了 %d 次，放空 %d 次），峰值 %.2f",
                         statIn, Double(statIn) / 16000, statOut, statCalls, statShort, statPeak))
        lock.unlock()
        restoreInput()
    }

    /// 启动时调用：上次切到 BlackHole 后没切回去（App 被强退）就切回去。
    func restoreIfNeeded() {
        guard UserDefaults.standard.string(forKey: savedKey) != nil else { return }
        if let dev = Self.loopbackDevice(), Self.defaultInput() == dev {
            savedInputUID = UserDefaults.standard.string(forKey: savedKey)
            restoreInput()
            Log.write("上次退出时默认输入还是虚拟麦克风，已切回")
        } else { UserDefaults.standard.removeObject(forKey: savedKey) }
    }

    private func restoreInput() {
        if let uid = savedInputUID, let dev = Self.devices().first(where: { Self.uid($0) == uid }) {
            Self.setDefaultInput(dev)
        } else if let builtIn = Self.devices().first(where: { Self.transport($0) == kAudioDeviceTransportTypeBuiltIn && Self.channels($0, input: true) > 0 }) {
            Self.setDefaultInput(builtIn)
        }
        savedInputUID = nil
        UserDefaults.standard.removeObject(forKey: savedKey)
    }

    // MARK: 往 BlackHole 输出（AUHAL，格式和采样率转换交给它）

    private func openUnit(_ dev: AudioDeviceID) -> String? {
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let comp = AudioComponentFindNext(nil, &desc) else { return "找不到系统的音频输出组件" }
        var u: AudioUnit?
        guard AudioComponentInstanceNew(comp, &u) == noErr, let u else { return "打开音频输出失败" }
        var d = dev
        var st = AudioUnitSetProperty(u, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &d, UInt32(MemoryLayout<AudioDeviceID>.size))
        // 我们给的格式：16 kHz、单声道、Float32。AUHAL 自己转成 BlackHole 的采样率和声道。
        var fmt = AudioStreamBasicDescription(mSampleRate: 16_000, mFormatID: kAudioFormatLinearPCM,
                                              mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                              mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        if st == noErr { st = AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) }
        var cb = AURenderCallbackStruct(inputProc: { ref, _, _, _, frames, data in
            let me = Unmanaged<RemoteMic>.fromOpaque(ref).takeUnretainedValue()
            guard let buf = UnsafeMutableAudioBufferListPointer(data)?.first, let p = buf.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            me.fill(p, Int(frames))
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        if st == noErr { st = AudioUnitSetProperty(u, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) }
        if st == noErr { st = AudioUnitInitialize(u) }
        if st == noErr { st = AudioOutputUnitStart(u) }
        guard st == noErr else { AudioComponentInstanceDispose(u); return "打开虚拟麦克风失败（\(st)）" }
        unit = u
        return nil
    }

    /// 声卡要数据：有就给，没有就补静音（遥控器的包成批到，偶尔慢一点）。
    private func fill(_ out: UnsafeMutablePointer<Float>, _ n: Int) {
        lock.lock(); defer { lock.unlock() }
        if !primed && (count >= primeFrames || draining) { primed = true }
        let take = primed ? min(n, count) : 0
        statCalls += 1; statOut += take
        if primed && take < n && !draining { primed = false; statShort += 1 }        // 放空了：重新攒
        for i in 0..<take { out[i] = ring[(readPos + i) % ring.count] }
        readPos = (readPos + take) % ring.count
        count -= take
        for i in take..<n { out[i] = 0 }
    }

    // MARK: CoreAudio 小工具

    private static func prop<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ zero: T) -> T? {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var v = zero
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func devices() -> [AudioDeviceID] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func name(_ dev: AudioDeviceID) -> String? {
        prop(dev, kAudioObjectPropertyName, Unmanaged<CFString>?.none)?.map { $0.takeRetainedValue() as String }
    }
    static func uid(_ dev: AudioDeviceID) -> String? {
        prop(dev, kAudioDevicePropertyDeviceUID, Unmanaged<CFString>?.none)?.map { $0.takeRetainedValue() as String }
    }
    static func transport(_ dev: AudioDeviceID) -> UInt32 { prop(dev, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0 }

    static func channels(_ dev: AudioDeviceID, input: Bool) -> Int {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func defaultInput() -> AudioDeviceID? {
        prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioDeviceID(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    static func setDefaultInput(_ dev: AudioDeviceID) {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var d = dev
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &d)
    }
}
