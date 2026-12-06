import Foundation
import IOKit.hid

/// 监听一支遥控器：连接/断开、每个键的按下/松开、说话键的开始/结束。
/// 所有回调都在主线程（主 RunLoop）上触发。需要"输入监控"权限。
public final class RemoteMonitor {
    public enum Access { case granted, denied, undetermined }
    public enum TalkEndReason: String { case released, disconnected, simulated }

    /// 可以在运行中替换（比如校准后说话键换了信号）。厂商号/产品号的改动要重新 start() 才生效。
    public var config: RemoteConfig
    public var onConnection: ((_ connected: Bool, _ productName: String?) -> Void)?
    public var onKey: ((_ key: RemoteKey, _ down: Bool, _ heldSeconds: Double?) -> Void)?
    public var onTalkBegan: (() -> Void)?
    /// voiceBytes：按住期间遥控器发来的语音数据字节数（只计数）。
    public var onTalkEnded: ((_ seconds: Double, _ reason: TalkEndReason, _ voiceBytes: Int) -> Void)?

    /// 遥控器发来的非键盘原始报告（语音数据、控制消息）。第一个字节是报告号。缓冲区只在回调期间有效。
    public var onRawReport: ((_ reportID: UInt32, _ bytes: UnsafeBufferPointer<UInt8>) -> Void)?

    /// 按键类的原始报告（报告号小于 4）。只用于排查"按了没反应"的键。
    public var onKeyReport: ((_ reportID: UInt32, _ bytes: UnsafeBufferPointer<UInt8>) -> Void)?

    public private(set) var isConnected = false
    public private(set) var isTalking = false
    public private(set) var voiceBytes = 0

    private var manager: IOHIDManager?
    private var devices = Set<IOHIDDevice>()
    private var downAt: [RemoteKey: Double] = [:]
    private var talkStart: Double = 0
    private var reportKeys = Set<Int>()

    public init(config: RemoteConfig = .tmallM17S) { self.config = config }

    public static func access() -> Access {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: return .granted
        case kIOHIDAccessTypeDenied: return .denied
        default: return .undetermined
        }
    }

    /// 弹出系统的授权请求（只在"未决定"时会弹窗）。
    @discardableResult public static func requestAccess() -> Bool { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    /// 开始监听。返回 IOKit 的结果码，0 表示成功。
    /// 注意：必须一开始就用普通方式打开。先尝试独占、失败后再普通打开会收不到任何事件（实测）。
    @discardableResult public func start() -> IOReturn {
        stop()
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: config.vendorID, kIOHIDProductIDKey: config.productID] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, dev in
            Unmanaged<RemoteMonitor>.fromOpaque(ctx!).takeUnretainedValue().deviceAdded(dev)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, dev in
            Unmanaged<RemoteMonitor>.fromOpaque(ctx!).takeUnretainedValue().deviceRemoved(dev)
        }, ctx)
        IOHIDManagerRegisterInputValueCallback(mgr, { ctx, _, _, value in
            Unmanaged<RemoteMonitor>.fromOpaque(ctx!).takeUnretainedValue().input(value)
        }, ctx)
        IOHIDManagerRegisterInputReportCallback(mgr, { ctx, _, _, _, reportID, report, length in
            Unmanaged<RemoteMonitor>.fromOpaque(ctx!).takeUnretainedValue().report(reportID, report, length)
        }, ctx)
        // commonModes：菜单打开时（事件跟踪模式）也能收到按键。
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        manager = mgr
        return IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    public func stop() {
        guard let mgr = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        devices.removeAll()
        endTalk(.disconnected)
        downAt.removeAll()
        reportKeys.removeAll()
        if isConnected { isConnected = false; onConnection?(false, nil) }
    }

    /// 测试用：不碰遥控器，走一遍"开始说话 → 结束说话"。
    public func simulateTalk(seconds: Double = 1.0) {
        guard !isTalking else { return }
        beginTalk()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.endTalk(.simulated) }
    }

    /// 给遥控器发一条输出报告（第一个字节是报告号）。返回 IOKit 结果码。
    @discardableResult public func sendOutputReport(_ bytes: [UInt8]) -> IOReturn {
        guard let dev = devices.first, let id = bytes.first else { return kIOReturnNoDevice }
        return IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, CFIndex(id), bytes, bytes.count)
    }

    /// 主动读一条输入报告。读不到返回 nil。
    public func readInputReport(id: UInt8, length: Int = 21) -> [UInt8]? {
        guard let dev = devices.first else { return nil }
        var buf = [UInt8](repeating: 0, count: length)
        var len = CFIndex(length)
        let r = IOHIDDeviceGetReport(dev, kIOHIDReportTypeInput, CFIndex(id), &buf, &len)
        return r == kIOReturnSuccess ? Array(buf.prefix(len)) : nil
    }

    // MARK: - 内部

    private func deviceAdded(_ dev: IOHIDDevice) {
        devices.insert(dev)
        guard !isConnected else { return }
        isConnected = true
        onConnection?(true, IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String)
    }

    private func deviceRemoved(_ dev: IOHIDDevice) {
        devices.remove(dev)
        guard devices.isEmpty, isConnected else { return }
        // 按住说话时断线：必须补一个"结束"，否则订阅方会一直以为在说话。
        endTalk(.disconnected)
        downAt.removeAll()
        reportKeys.removeAll()
        isConnected = false
        onConnection?(false, nil)
    }

    private func input(_ value: IOHIDValue) {
        let el = IOHIDValueGetElement(value)
        let page = Int(IOHIDElementGetUsagePage(el))
        let rawUsage = IOHIDElementGetUsage(el)
        if rawUsage == 0xFFFF_FFFF { return }                       // 数组占位，不是真按键
        let usage = Int(rawUsage)
        if page == 7 && (usage < 4 || usage > 231) { return }       // 键盘滚动占位
        if page >= 0xFF00 { return }                                // 厂商自定义数据（语音）在原始报告里统计
        if IOHIDValueGetLength(value) > 8 { return }
        // 键盘类的键改从原始报告里读（见 keyboardReport）：系统按"元素"拆出来的事件里收不到音量键（用途 128/129，实测）。
        if page == 7 && config.keyboardReportID != nil { return }
        handle(RemoteKey(page: page, usage: usage), down: IOHIDValueGetIntegerValue(value) != 0)
    }

    private func handle(_ key: RemoteKey, down: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        if down {
            if downAt[key] != nil { return }                        // 重复的按下
            downAt[key] = now
            onKey?(key, true, nil)
            if key == config.talkKey { beginTalk() }
        } else {
            let held = downAt.removeValue(forKey: key).map { now - $0 }
            onKey?(key, false, held)
            if key == config.talkKey { endTalk(.released) }
        }
    }

    /// 标准键盘报告：[报告号, 修饰键位图, 保留, 最多 6 个按下的键]。和上一份对比得出按下/松开。
    private func keyboardReport(_ bytes: UnsafeBufferPointer<UInt8>) {
        guard bytes.count >= 4 else { return }
        var now = Set<Int>()
        for bit in 0..<8 where bytes[1] & (1 << UInt8(bit)) != 0 { now.insert(224 + bit) }
        for b in bytes[3...] where b >= 4 { now.insert(Int(b)) }
        let released = reportKeys.subtracting(now), added = now.subtracting(reportKeys)
        reportKeys = now
        for u in released.sorted() { handle(RemoteKey(page: 7, usage: u), down: false) }
        for u in added.sorted() { handle(RemoteKey(page: 7, usage: u), down: true) }
    }

    private func report(_ reportID: UInt32, _ report: UnsafeMutablePointer<UInt8>, _ length: CFIndex) {
        if reportID == config.keyboardReportID { keyboardReport(UnsafeBufferPointer(start: report, count: length)) }
        if isTalking, config.voiceReportIDs.contains(reportID) { voiceBytes += length }
        if reportID >= 4 { onRawReport?(reportID, UnsafeBufferPointer(start: report, count: length)) }
        else { onKeyReport?(reportID, UnsafeBufferPointer(start: report, count: length)) }
    }

    private func beginTalk() {
        guard !isTalking else { return }
        isTalking = true
        voiceBytes = 0
        talkStart = CFAbsoluteTimeGetCurrent()
        onTalkBegan?()
    }

    private func endTalk(_ reason: TalkEndReason) {
        guard isTalking else { return }
        isTalking = false
        onTalkEnded?(CFAbsoluteTimeGetCurrent() - talkStart, reason, voiceBytes)
    }
}
