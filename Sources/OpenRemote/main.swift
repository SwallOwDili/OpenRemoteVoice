// OpenRemote：菜单栏小应用。显示遥控器在线/电量/实时按键，按住语音键时显示"正在说话"并对外广播事件。
import AppKit
import RemoteKit
import SwiftUI

// MARK: - 日志（只记按键和字节统计，不记任何语音内容）

enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OpenRemote.log")
    static let fmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MM-dd HH:mm:ss.SSS"; return f }()
    static func start() {
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 1_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
    }
    static func write(_ s: String) {
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        h.seekToEndOfFile()
        h.write("[\(fmt.string(from: Date()))] \(s)\n".data(using: .utf8)!)
        try? h.close()
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 设置页里的按钮要调到菜单栏那边的更新对话框。
    static weak var shared: AppDelegate?
    let model = RemoteModel.shared
    var config: RemoteConfig { model.base }
    lazy var monitor = RemoteMonitor(config: model.config)
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let hud = TalkHUD()

    /// 菜单顶部的设备头（小遥控器 + 名字 + 一行状态）。
    let menuStatus = MenuStatus()
    let launch = LaunchAtLogin()
    lazy var launchToggle = NSMenuItem(title: "登录时自动打开", action: #selector(toggleLaunch), keyEquivalent: "")
    let headerItem = NSMenuItem()
    let leakItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    lazy var speechToggle = NSMenuItem(title: "语音输入", action: #selector(toggleSpeech), keyEquivalent: "")
    lazy var settingsWindow = SettingsWindowController(onSpeechSaved: { [weak self] in
        Log.write("语音识别设置已保存：\(SpeechSettings.active ? "开启" : (SpeechSettings.enabled ? "开启但未配置完整" : "关闭"))")
        self?.render()
    })
    /// 校准过程中按到了说话键：这一次不当作说话。
    var talkMuted = false
    /// 这一次语音键交给了豆包输入法（松开时要结束豆包的听写）。
    var imeTalking = false
    var recording: RemoteVoiceRecording?
    /// 长按设成"按住说话（Mac 麦克风）"时用的录音。
    let mic = MicRecorder()
    var levelDecoder = RemoteVoiceDecoder()
    var recognizing = 0
    lazy var accessItem = NSMenuItem(title: "打开“输入监控”设置…", action: #selector(openSettings), keyEquivalent: "")

    /// 菜单里的「检查更新…」（标题随检查结果变）和更新对话框是否正开着。
    var updateMenuItem: NSMenuItem?
    var updateAlertShowing = false
    var access = RemoteMonitor.Access.undetermined
    var battery: Int?
    var openResult: IOReturn = 0
    var accessTimer: Timer?
    var batteryTimer: Timer?
    var lastRemoteDown: (keyCode: UInt16, at: Double)?
    var leakCount = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        Log.start()
        Log.write("启动 \(Bundle.main.bundlePath)")
        buildMenu()
        startUpdates()
        RemoteMic.shared.restoreIfNeeded()
        wireMonitor()
        model.onChanged = { [weak self] in
            guard let self else { return }
            self.monitor.config = self.model.config
            if self.monitor.isConnected { self.applyBlock() }
        }
        monitor.onRawReport = { [weak self] id, bytes in
            guard let self else { return }
            if self.config.voiceReportIDs.contains(id), bytes.count > 1 {
                if self.recording != nil { self.recording?.append(payload: bytes.dropFirst(), time: CFAbsoluteTimeGetCurrent()) }
                // 浮窗波形用的音量：解出这一包的声音只算一个响度数字，不保留。
                if self.monitor.isTalking {
                    let pcm = self.levelDecoder.decode(bytes.dropFirst())
                    RemoteMic.shared.push(pcm)                                  // 语音键交给豆包时：实时送进虚拟麦克风
                    self.talkSamples += pcm.count
                    if !pcm.isEmpty {
                        let mean = pcm.reduce(0.0) { $0 + Double($1) } / Double(pcm.count)
                        let rms = (pcm.reduce(0.0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / Double(pcm.count)).squareRoot()
                        self.hud.pushLevel(Float(min(1, rms / 1500)))
                    }
                }
            }
            self.captureHook?(id, bytes)
        }
        wireCapture()
        // 排查用：把按键类的原始报告写进日志（defaults write … debugRawKeys -bool true）。只有遥控器自己的按键，没有语音。
        if UserDefaults.standard.bool(forKey: "debugRawKeys") {
            monitor.onKeyReport = { id, bytes in
                Log.write("原始按键报告 \(id): " + bytes.map { String(format: "%02x", $0) }.joined(separator: " "))
            }
        }

        access = RemoteMonitor.access()
        if access != .granted {
            Log.write("没有输入监控权限，发起请求")
            RemoteMonitor.requestAccess()
            // 用户在系统设置里打开开关后，重启自己才能真正拿到权限。
            accessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                guard RemoteMonitor.access() == .granted else { return }
                Log.write("已获得输入监控权限，重启自己")
                self?.relaunch()
            }
        } else {
            // 开着辅助功能时系统也会回答"已授权"，但输入监控列表里可能根本没有本应用（例如换了签名证书），
            // 遥控器的按键报告就收不到。这里照样申请一次：真有权限时什么也不弹，没登记时会把本应用加进列表。
            RemoteMonitor.requestAccess()
            openResult = monitor.start()
            Log.write(String(format: "开始监听，结果 0x%08X", openResult))
        }
        // 测试入口：别的进程发这个通知，就走一遍"开始说话→结束说话"（不需要碰遥控器）。
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.simulateTalk"),
                                                            object: nil, queue: .main) { [weak self] _ in self?.simulate() }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.openSettings"),
                                                            object: nil, queue: .main) { [weak self] n in
            self?.settingsWindow.show(tab: (n.object as? String).flatMap(SettingsWindowController.Tab.init(rawValue:)))
            Log.write("设置窗口号 \(self?.settingsWindow.window?.windowNumber ?? 0)")
        }
        // 调试：模拟一个按键事件（"页/用途/1或0"），用来不碰遥控器检查界面联动。需要手动打开 debugHooks 开关。
        if UserDefaults.standard.bool(forKey: "debugHooks") {
            Log.write("浮窗窗口号 \(hud.windowNumber)")
            // 调试：直接让浮窗显示某个状态，用来截图检查样子。
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.hud"),
                                                                object: nil, queue: .main) { [weak self] n in
                switch n.object as? String {
                case "recording":
                    self?.hud.show()
                    // 设计稿那一排波形的高度（最高 28），每 4 个音量推一格
                    for h in [6, 10, 16, 22, 14, 26, 18, 9, 20, 28, 24, 12, 17, 27, 21, 11, 15, 23, 13, 8, 12, 6] {
                        for _ in 0..<4 { self?.hud.pushLevel(Float(h) / 28) }
                    }
                case "loading": self?.hud.showLoading()
                case "typed": self?.hud.showText("你在做什么？", detail: "已输入", success: true, seconds: 0)
                case "copied": self?.hud.showText("帮我看一下现在几点了。", detail: "已复制，⌘V 粘贴", seconds: 0)
                case "warning": self?.hud.showText("没听清，离遥控器近一点再说一次", warning: true, seconds: 0)
                case "incomplete": self?.hud.showText("遥控器声音只收到 35%，认不出字", detail: "重开「语音完整传输」", warning: true, seconds: 0)
                default: self?.hud.hide()
                }
            }
            Log.write("系统音量图标接口：\(SystemVolume.current.map { SystemOSD.showVolume($0) ? "可用" : "不可用" } ?? "读不到音量")")
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.key"),
                                                                object: nil, queue: .main) { [weak self] n in
                guard let p = (n.object as? String)?.split(separator: "/"), p.count == 3, let page = Int(p[0]), let usage = Int(p[1]) else { return }
                self?.handleKey(RemoteKey(page: page, usage: usage), down: p[2] == "1", held: nil)
            }
            // 调试：选中某个键、把设置窗口改成指定大小（"920x812"），用来和设计稿按同样状态、同样尺寸对比。
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.select"),
                                                                object: nil, queue: .main) { [weak self] n in
                if let id = n.object as? String { self?.model.selected = id }
            }
            // 调试：只切本应用的外观（"dark" / "light" / 其他=跟随系统），用来对照深色设计稿，不改系统设置。
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.appearance"),
                                                                object: nil, queue: .main) { n in
                switch n.object as? String {
                case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                case "light": NSApp.appearance = NSAppearance(named: .aqua)
                default: NSApp.appearance = nil
                }
            }
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.resize"),
                                                                object: nil, queue: .main) { [weak self] n in
                guard let p = (n.object as? String)?.split(separator: "x"), p.count == 2, let w = Double(p[0]), let h = Double(p[1]) else { return }
                self?.settingsWindow.window?.setContentSize(NSSize(width: w, height: h))
            }
            // 调试：在屏幕左上角弹出菜单栏菜单，用来截图检查样子（不用找菜单栏图标）。
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.menu"),
                                                                object: nil, queue: .main) { [weak self] _ in
                guard let self, let menu = self.statusItem.menu, let screen = NSScreen.main else { return }
                // 菜单弹出后在事件跟踪模式里运行，用 common 模式的定时器记下菜单窗口号，截完图自动收起。
                let t = Timer(timeInterval: 0.6, repeats: false) { _ in
                    let ids = NSApp.windows.filter { $0.isVisible && $0.level.rawValue > NSWindow.Level.normal.rawValue && $0 !== self.hud }
                        .map { "\($0.windowNumber)" }
                    Log.write("菜单窗口号 \(ids.joined(separator: " "))")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { menu.cancelTracking() }
                }
                RunLoop.main.add(t, forMode: .common)
                DispatchQueue.main.async { menu.popUp(positioning: nil, at: NSPoint(x: 80, y: screen.frame.maxY - 80), in: nil) }
            }
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(RemoteEvent.prefix + ".debug.calibrate"),
                                                                object: nil, queue: .main) { [weak self] n in
                if let id = n.object as? String { self?.model.calibrate(id) }
            }
        }
        installLeakDetector()
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in self?.refreshBattery() }
        render()
    }

    /// 已经在运行时又被"打开"（启动台、Finder 里再点一次，或者遥控器的"打开应用"选了 OpenRemote 自己）：
    /// 菜单栏应用没有主窗口，不处理的话看起来什么都没发生，所以打开设置窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    func applicationWillTerminate(_ note: Notification) {
        RemoteMic.shared.stop()                                              // 切回原来的默认输入
        // 退出时撤掉按键拦截，遥控器恢复成普通键盘。同步等一下，保证命令跑完。
        if monitor.isConnected {
            let sem = DispatchSemaphore(value: 0)
            KeyBlocker.apply(config: config, keys: []) { _, _ in sem.signal() }
            // 回调在主线程，这里转一下 RunLoop 等它。
            let deadline = Date().addingTimeInterval(2)
            while sem.wait(timeout: .now()) == .timedOut && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        Log.write("退出")
    }

    // MARK: 监听

    func wireMonitor() {
        monitor.onConnection = { [weak self] connected, name in
            guard let self else { return }
            Log.write(connected ? "遥控器已连接（\(name ?? "?")）" : "遥控器已断开")
            RemoteEvent.post(RemoteEvent.connection, ["connected": connected ? "1" : "0"])
            self.model.connected = connected
            if connected {
                self.applyBlock()
                self.refreshBattery()
            } else { self.model.disconnected(); self.model.battery = nil; self.resetPresses() }
            self.render()
        }
        monitor.onKey = { [weak self] key, down, held in self?.handleKey(key, down: down, held: held) }
        monitor.onTalkBegan = { [weak self] in
            if let self, let talk = self.model.bindings[self.config.talkButtonID], self.model.swallowed.contains(talk) { self.talkMuted = true; return }
            if let self, SpeechSettings.voiceKeyUsesIME {
                // 语音键交给豆包输入法：按一下豆包的语音快捷键开始，松开时再按一下结束。遥控器的声音不收、不识别。
                self.imeTalking = true
                self.imeSession += 1
                self.talkSamples = 0
                RemoteEvent.post(RemoteEvent.talkBegan, ["source": "ime"])
                self.beginImeTalk()
                return
            }
            Log.write("开始说话")
            RemoteEvent.post(RemoteEvent.talkBegan)
            self?.recording = SpeechSettings.active ? RemoteVoiceRecording() : nil
            self?.levelDecoder = RemoteVoiceDecoder()
            self?.hud.show()
            self?.render()
        }
        monitor.onTalkEnded = { [weak self] seconds, reason, bytes in
            if self?.talkMuted == true { self?.talkMuted = false; return }
            if let self, self.imeTalking {
                self.imeTalking = false
                RemoteEvent.post(RemoteEvent.talkEnded, ["seconds": String(format: "%.3f", seconds), "reason": reason.rawValue, "source": "ime"])
                self.endImeTalk(seconds: seconds)
                return
            }
            Log.write(String(format: "结束说话 %.2f 秒（%@），语音数据 %d 字节", seconds, reason.rawValue, bytes))
            RemoteEvent.post(RemoteEvent.talkEnded, ["seconds": String(format: "%.3f", seconds), "reason": reason.rawValue, "voiceBytes": "\(bytes)"])
            // 这段话接下来要送去识别的话，浮窗直接切到"正在识别"，不先消失再出现。
            if let self, self.recording != nil, SpeechSettings.active, reason != .simulated, seconds >= 0.4 { self.hud.showLoading() }
            else { self?.hud.hide() }
            self?.render()
            // 松开后还会有零星尾包，稍等再收尾
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self?.flushCapture()
                if reason != .simulated { self?.finishRecording(talkSeconds: seconds) } else { self?.recording = nil }
            }
        }
    }

    // MARK: 语音键交给豆包输入法
    // 装了虚拟麦克风（BlackHole）：默认输入切到它，遥控器的声音实时送进去，豆包听到的就是遥控器。
    // 没装：豆包用系统默认输入（一般是 Mac 自己的麦克风，合盖时不能用）。

    /// 每按一次语音键加一，松开后的延时收尾用它判断是不是已经开始了新的一次。
    var imeSession = 0
    /// 这一次用的是遥控器的声音（虚拟麦克风）。
    var imeViaRemoteMic = false
    /// 这一次按住语音键期间收到的声音采样数（只是个数字，用来判断蓝牙有没有把声音送全）。
    var talkSamples = 0
    /// 声音不全的提醒上次是什么时候弹的（不每次都弹）。
    var lastIncompleteWarning: CFAbsoluteTime = 0

    func beginImeTalk() {
        imeViaRemoteMic = false
        if RemoteMic.isAvailable {
            if let problem = RemoteMic.shared.start() {
                Log.write("虚拟麦克风没打开：\(problem)，豆包改用系统默认输入")
            } else { imeViaRemoteMic = true }
        } else if MicRecorder.builtInMicBlockedByLid() {
            Log.write("语音键（豆包）：Mac 合着盖，没有虚拟麦克风，不唤起")
            hud.showText("Mac 合盖了，豆包听不到。装上虚拟麦克风 BlackHole 后就能用遥控器的麦克风", warning: true, seconds: 4)
            imeTalking = false
            return
        }
        let session = imeSession
        // 先让系统把默认输入换好，再唤起豆包（豆包开始录音时打开的是当时的默认输入）。
        DispatchQueue.main.asyncAfter(deadline: .now() + (imeViaRemoteMic ? 0.2 : 0)) { [weak self] in
            guard let self, self.imeSession == session else { return }
            if let problem = ImeVoice.press() {
                Log.write("语音键（豆包）没执行：\(problem)")
                self.hud.showText(problem, warning: true, seconds: 3)
                RemoteMic.shared.stop()
            } else { Log.write("语音键：开始豆包语音输入（\(self.imeViaRemoteMic ? "遥控器麦克风" : "系统默认输入")）") }
        }
    }

    func endImeTalk(seconds: Double) {
        let session = imeSession, viaRemote = imeViaRemoteMic
        if viaRemote { checkVoiceCompleteness(seconds: seconds) }
        if viaRemote { RemoteMic.shared.finish() }
        // 遥控器松开后还有尾包，等声音送完再结束豆包；豆包结束后还要一会儿出结果，再晚一点切回原来的输入。
        DispatchQueue.main.asyncAfter(deadline: .now() + (viaRemote ? 0.4 : 0)) { [weak self] in
            guard let self, self.imeSession == session else { return }
            if ImeVoice.press() == nil { Log.write(String(format: "语音键：结束豆包语音输入（%.2f 秒）", seconds)) }
            guard viaRemote else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, self.imeSession == session || !self.imeTalking else { return }
                if !self.imeTalking { RemoteMic.shared.stop() }
            }
        }
    }

    /// 按住语音键这段时间里，遥控器的声音收到了多少。
    /// macOS 在蓝牙键盘、鼠标重新连上（比如 Mac 睡醒后）时，会把遥控器的连接一起调回慢速，只能送约三分之一的声音，
    /// 这时豆包和识别服务都认不出字。发现了就提醒：把"语音完整传输"关掉再打开（重启系统蓝牙），遥控器重连后就恢复。
    /// 返回收到的比例（0～1）；按得太短算不准时返回 nil。
    @discardableResult func checkVoiceCompleteness(seconds: Double, samples: Int? = nil) -> Double? {
        // 按下后遥控器要一会儿才开始送声音，太短的按法不判断。
        guard seconds >= 1.2 else { return nil }
        let got = Double(samples ?? talkSamples) / Double(RemoteVoiceDecoder.sampleRate)
        let ratio = min(1, got / seconds)
        Log.write(String(format: "语音完整度 %.0f%%（按住 %.2f 秒，收到 %.2f 秒）", ratio * 100, seconds, got))
        guard ratio < 0.7 else { return ratio }
        if recoverBluetooth(ratio: ratio) { return ratio }
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastIncompleteWarning > 20 {
            lastIncompleteWarning = now
            // 浮窗放不下长句：文字说现象，标签说怎么办（设置 →「权限与日志」→ 关掉再打开「语音完整传输」）。
            hud.showText(String(format: "遥控器声音只收到 %.0f%%，认不出字", ratio * 100),
                         detail: "重开「语音完整传输」", warning: true, seconds: 6)
        }
        return ratio
    }

    /// 上次自动重启系统蓝牙的时间。
    var lastAutoRestart: CFAbsoluteTime = 0

    /// 打开了"自动重连遥控器"时：重启系统蓝牙服务，遥控器重连后重新申请快速连接。返回 true 表示已经在重连。
    /// 遥控器有时比键盘鼠标先连上，又被它们压回慢速，一次不一定成功；下次按语音键还不全，过了冷却时间就再重启一次。
    func recoverBluetooth(ratio: Double) -> Bool {
        guard BluetoothTweak.voice.isOn, BluetoothAutoRecover.isInstalled else { return false }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastAutoRestart > 45 else {
            Log.write("语音不全，但 \(Int(now - lastAutoRestart)) 秒前刚自动重连过，这次不重连")
            return false
        }
        lastAutoRestart = now
        // 等豆包结束、虚拟麦克风切回原来的输入之后再重启（重启时蓝牙设备全部断开几秒）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if let problem = BluetoothAutoRecover.restartBluetooth() {
                Log.write("自动重连遥控器失败：\(problem)")
                self?.hud.showText("自动重连遥控器失败", detail: "重开「语音完整传输」", warning: true, seconds: 5)
            } else {
                Log.write(String(format: "语音只收到 %.0f%%，已自动重启系统蓝牙，等遥控器重连", ratio * 100))
            }
        }
        hud.showText(String(format: "声音只收到 %.0f%%，正在重连遥控器", ratio * 100), detail: "几秒后再说", warning: true, seconds: 5)
        return true
    }

    func handleKey(_ key: RemoteKey, down: Bool, held: Double?) {
        if model.keyEvent(key, down: down) {
            if down { Log.write("校准：记录信号 \(key.id)") }
            return
        }
        let button = model.button(for: key)
        let name = button?.title ?? key.id
        let heldText = held.map { String(format: "，按住 %.2f 秒", $0) } ?? ""
        Log.write("\(down ? "按下" : "松开") \(name)（\(key.id)）\(heldText)")
        RemoteEvent.post(RemoteEvent.key, ["page": "\(key.page)", "usage": "\(key.usage)", "name": name, "down": down ? "1" : "0"])
        guard let button, button.id != config.talkButtonID else { return }
        recognize(button, key: key, down: down)
        let action = model.action(for: button.id)
        // 漏键自检只看"应该被拦住"的键；交给系统或自己模拟按键的不算漏。
        if down, action.kind != .passthrough, action.kind != .keystroke, key.page == 7, let code = RemoteModel.macKeyCodes[key.usage] {
            lastRemoteDown = (code, CFAbsoluteTimeGetCurrent())
        }
        // 配了长按或连按的键要等一等才知道是哪种按法；没配的键照旧，按下就执行。
        let long = model.longAction(button.id), multi = model.multiAction(button.id)
        if long != nil || !multi.isEmpty || presses[button.id] != nil {
            // "交给系统"的键这时已经被拦下来：短按由 App 模拟这个键原来的 Mac 按键；按住（没设长按时）像键盘一样连发。
            let system = action == .passthrough
            let tap = system ? (model.systemKeystroke(button.id) ?? ButtonAction.none) : action
            handlePress(button, key: key, down: down, tap: tap, long: long, multi: multi, tapRepeats: system)
            return
        }
        if !down {
            stopRepeat(key)
            _ = ActionRunner.run(action, phase: .up)
            return
        }
        if action.repeatsWhileHeld { startRepeat(key, action: action) }
        perform(action, name: name)
    }

    /// 执行一个动作的"按下"，没执行成功就在浮窗里说原因。via：哪种按法触发的（日志用）。
    func perform(_ action: ButtonAction, name: String, via: String = "") {
        guard action.kind != .none, action.kind != .passthrough else {
            if !via.isEmpty { Log.write("「\(name)」\(via)：不做事") }
            return
        }
        if let problem = ActionRunner.run(action) {
            Log.write("「\(name)」\(via)的动作没执行：\(problem)")
            hud.showText("「\(name)」\(via)：\(problem)", warning: true, seconds: 3)
        } else { Log.write("「\(name)」\(via)执行动作：\(action.kind.rawValue)\(action.kind == .media && !ActionRunner.accessibilityGranted ? "（没有辅助功能权限，用近似方式）" : "")") }
    }

    // MARK: 短按 / 长按 / 连按 N 次（只对配了长按或连按的键）
    //
    // 一组：每次松开后 PressTiming.doubleGap 秒内又按下，算同一组，数这一组按了几下（N）。
    // 第一下按住到 PressTiming.longPress 还没松 → 执行长按（没配长按就执行短按的动作，等于"按住"），这一组结束。
    // 按到设置里最大的那个次数 → 不用再等，按下就执行那个次数的动作（只设了连按 2 次时，第二下按下就执行，和以前一样快）。
    // 否则最后一下松开 doubleGap 秒后没有下一下 → N = 1 执行短按；N 有设置就执行连按 N 次的动作；
    //   N 没设置 → 当作 N 次短按，短按的动作执行 N 次（和没设连按时一样）。
    // 只设了长按、没设连按的键不用等第二下，松开就执行短按。
    // 判定出来的动作如果是音量这种按住连发的，按住期间照样连发，松开才停；其余动作执行一次（按下 + 松开）。

    struct Press {
        var count = 0
        var isDown = false
        var holdTimer: Timer?
        var gapTimer: Timer?
        /// 这一组已经执行过（长按、按住、按到最大次数的连按）；松开时只收尾（停连发、发"松开"）。
        var resolved: ButtonAction?
        /// 豆包语音是按住开始的：松开时要再按一下豆包的快捷键结束。
        var imeHold = false
    }
    /// 正在进行中的一组按键（按实体键 id）。
    var presses: [String: Press] = [:]

    /// tapRepeats：没设长按时，按住要不要像键盘那样连发短按的动作（"交给系统"的键模拟原来的按键时要，方向键按住才能一直移动）。
    func handlePress(_ button: RemoteButton, key: RemoteKey, down: Bool, tap: ButtonAction, long: ButtonAction?, multi: [Int: ButtonAction],
                     tapRepeats: Bool = false) {
        let id = button.id, name = button.title
        if down {
            var p = presses[id] ?? Press()
            if p.isDown { return }                                             // 重复的按下
            p.gapTimer?.invalidate(); p.gapTimer = nil
            p.isDown = true
            p.count += 1
            if p.count >= 2, let a = multi[p.count], p.count == multi.keys.max() {
                p.resolved = a
                presses[id] = p
                begin(a, key: key, name: name, via: PressCount.title(p.count))
                return
            }
            if p.count == 1 {
                let t = Timer(timeInterval: PressTiming.longPress, repeats: false) { [weak self] _ in
                    guard let self, var p = self.presses[id], p.isDown, p.count == 1, p.resolved == nil else { return }
                    let a = long ?? tap
                    p.holdTimer = nil; p.resolved = a
                    p.imeHold = a == .imeVoice
                    self.presses[id] = p
                    // 长按设成快捷键：像键盘那样按住连发（长按 ⌫ = 按住一直删）。已经等了 longPress 秒，相当于键盘的连发延迟，接着就按系统的连发间隔发。
                    self.begin(a, key: key, name: name, via: long != nil ? "长按" : "按住",
                               holdRepeats: long != nil ? a.kind == .keystroke : tapRepeats && a.kind == .keystroke)
                }
                RunLoop.main.add(t, forMode: .common)
                p.holdTimer = t
            }
            presses[id] = p
            return
        }
        guard var p = presses[id], p.isDown else { return }
        p.isDown = false
        p.holdTimer?.invalidate(); p.holdTimer = nil
        if let a = p.resolved {
            presses[id] = nil
            if a == .talk { stopMicTalk(); return }
            if p.imeHold { perform(a, name: name, via: "松开"); return }
            stopRepeat(key)
            if a.repeatsWhileHeld { _ = ActionRunner.run(a, phase: .up) }
            return
        }
        if multi.isEmpty {                                                     // 只设了长按：不用等下一下
            presses[id] = nil
            click(tap, name: name, via: "短按")
            return
        }
        let t = Timer(timeInterval: PressTiming.doubleGap, repeats: false) { [weak self] _ in
            guard let self, let p = self.presses.removeValue(forKey: id) else { return }
            self.finishGroup(count: p.count, tap: tap, multi: multi, name: name)
        }
        RunLoop.main.add(t, forMode: .common)
        p.gapTimer = t
        presses[id] = p
    }

    /// 一组按完（最后一下松开后没再按）：按次数执行。
    func finishGroup(count: Int, tap: ButtonAction, multi: [Int: ButtonAction], name: String) {
        if count == 1 { click(tap, name: name, via: "短按"); return }
        if let a = multi[count] { click(a, name: name, via: PressCount.title(count)); return }
        Log.write("「\(name)」\(PressCount.title(count))没有设置动作，按短按执行 \(count) 次")
        for _ in 0..<count { click(tap, name: name, via: "短按") }
    }

    /// 判定出按法时执行：按住连发的动作开始连发（松开时停），其余执行一次。
    func begin(_ action: ButtonAction, key: RemoteKey, name: String, via: String, holdRepeats: Bool = false) {
        if action == .talk { startMicTalk(name: name, via: via); return }
        perform(action, name: name, via: via)
        if action.repeatsWhileHeld { startRepeat(key, action: action) }
        else if holdRepeats { startRepeat(key, action: action, delay: NSEvent.keyRepeatInterval) }
        else { _ = ActionRunner.run(action, phase: .up) }
    }

    /// 执行一次完整的按键（按下 + 松开）。
    func click(_ action: ButtonAction, name: String, via: String) {
        perform(action, name: name, via: via)
        _ = ActionRunner.run(action, phase: .up)
    }

    // MARK: 识别按法（所有键都识别，只用来显示、记日志、对外广播，不影响上面动作的执行时机）
    //
    // 一组按键：每次松开后 PressTiming.doubleGap 秒内又按下，就算同一组。
    // 第一下按住到 PressTiming.longPress 还没松 → 马上认作"长按"，这一组到此结束。
    // 否则最后一下松开后 doubleGap 秒内没有下一下 → 按了 1 下是"短按"，N 下是"连按 N 次"。
    // 只在松手时才发信号的键（菜单）看不出按了多久，永远不会认作长按。

    struct PressGroup {
        var count = 0
        var isDown = false
        var long = false
        var holdTimer: Timer?
        var gapTimer: Timer?
    }
    var pressGroups: [String: PressGroup] = [:]

    func recognize(_ button: RemoteButton, key: RemoteKey, down: Bool) {
        let id = button.id
        var g = pressGroups[id] ?? PressGroup()
        if down {
            guard !g.isDown else { return }
            g.gapTimer?.invalidate(); g.gapTimer = nil
            g.isDown = true
            g.count += 1
            if g.count == 1, button.holdDetectable {
                let t = Timer(timeInterval: PressTiming.longPress, repeats: false) { [weak self] _ in
                    guard let self, var g = self.pressGroups[id], g.isDown, g.count == 1 else { return }
                    g.long = true; g.holdTimer = nil
                    self.pressGroups[id] = g
                    self.report(button, key: key, kind: "long", count: 1, text: "长按")
                }
                RunLoop.main.add(t, forMode: .common)
                g.holdTimer = t
            }
        } else {
            guard g.isDown else { return }
            g.isDown = false
            g.holdTimer?.invalidate(); g.holdTimer = nil
            if g.long { pressGroups[id] = nil; return }
            let t = Timer(timeInterval: PressTiming.doubleGap, repeats: false) { [weak self] _ in
                guard let self, let g = self.pressGroups.removeValue(forKey: id) else { return }
                if g.count == 1 { self.report(button, key: key, kind: "short", count: 1, text: "短按") }
                else { self.report(button, key: key, kind: "multi", count: g.count, text: "连按 \(g.count) 次") }
            }
            RunLoop.main.add(t, forMode: .common)
            g.gapTimer = t
        }
        pressGroups[id] = g
    }

    func report(_ button: RemoteButton, key: RemoteKey, kind: String, count: Int, text: String) {
        Log.write("按法：\(button.title) \(text)")
        model.recognized(button.id, text)
        RemoteEvent.post(RemoteEvent.press, ["page": "\(key.page)", "usage": "\(key.usage)", "name": button.title, "kind": kind, "count": "\(count)"])
    }

    /// 断线：没执行完的这一组作废（已经在连发的由连发计时器自己收尾）。
    func resetPresses() {
        if mic.isRecording { stopMicTalk(discard: true) }
        presses.values.forEach { $0.holdTimer?.invalidate(); $0.gapTimer?.invalidate() }
        presses.removeAll()
        pressGroups.values.forEach { $0.holdTimer?.invalidate(); $0.gapTimer?.invalidate() }
        pressGroups.removeAll()
    }

    // 按住不放时像键盘那样连发：延迟和间隔取用户在系统设置里的"按键重复"；松开或断线就停。
    var repeatTimers: [RemoteKey: Timer] = [:]
    /// delay：第一次连发前等多久，默认是系统的连发延迟。
    func startRepeat(_ key: RemoteKey, action: ButtonAction, delay: Double = NSEvent.keyRepeatDelay) {
        stopRepeat(key)
        let t = Timer(fire: Date().addingTimeInterval(delay), interval: NSEvent.keyRepeatInterval, repeats: true) { [weak self] _ in
            guard let self, self.monitor.isConnected else {
                self?.stopRepeat(key)
                _ = ActionRunner.run(action, phase: .up)
                return
            }
            _ = ActionRunner.run(action, phase: .repeating)
        }
        RunLoop.main.add(t, forMode: .common)
        repeatTimers[key] = t
    }
    func stopRepeat(_ key: RemoteKey) { repeatTimers.removeValue(forKey: key)?.invalidate() }

    // 调试抓取：只有手动打开开关（defaults write io.github.SwallOwDili.OpenRemote debugCapture -bool true）才生效。
    // 把原始报告的十六进制写到 /tmp/openremote-capture.txt，用来分析压缩格式；分析完应关掉开关并删除文件。
    var captureLines: [String] = []
    var captureHook: ((UInt32, UnsafeBufferPointer<UInt8>) -> Void)?
    func wireCapture() {
        guard UserDefaults.standard.bool(forKey: "debugCapture") else { return }
        Log.write("调试抓取已打开 → /tmp/openremote-capture.txt")
        captureHook = { [weak self] id, bytes in
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            self?.captureLines.append(String(format: "%.4f %d %@", CFAbsoluteTimeGetCurrent(), id, hex))
            // 控制报告里不是"调试信息"(类型 3)的，直接进日志
            if id == 5, bytes.count > 2, bytes[2] != 3 { Log.write("控制报告: \(bytes.map { String(format: "%02x", $0) }.joined(separator: " "))") }
        }
        // 调试命令：往 /tmp/openremote-cmd 写一行十六进制。"get 5" 读输入报告；其余当输出报告发出（首字节是报告号）。
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let text = try? String(contentsOfFile: "/tmp/openremote-cmd", encoding: .utf8) else { return }
            try? FileManager.default.removeItem(atPath: "/tmp/openremote-cmd")
            for line in text.split(separator: "\n") {
                if line.hasPrefix("get ") {
                    let id = UInt8(line.dropFirst(4).trimmingCharacters(in: .whitespaces), radix: 16) ?? 5
                    let r = self.monitor.readInputReport(id: id)
                    Log.write("读报告 \(id): \(r.map { $0.map { String(format: "%02x", $0) }.joined(separator: " ") } ?? "失败")")
                } else {
                    let b = line.split(separator: " ").compactMap { UInt8($0, radix: 16) }
                    var payload = [UInt8](repeating: 0, count: 21)
                    for (i, v) in b.prefix(21).enumerated() { payload[i] = v }
                    let r = self.monitor.sendOutputReport(payload)
                    Log.write(String(format: "发命令 %@ → 0x%08X", String(line), r))
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
    }
    func flushCapture() {
        guard !captureLines.isEmpty else { return }
        try? (captureLines.joined(separator: "\n") + "\n").write(toFile: "/tmp/openremote-capture.txt", atomically: true, encoding: .utf8)
        Log.write("调试抓取：写出 \(captureLines.count) 条报告")
        captureLines.removeAll()
    }

    func applyBlock() {
        let keys = model.blockedKeys
        KeyBlocker.apply(config: config, keys: keys) { ok, detail in
            Log.write("按键拦截（\(keys.count) 个键）：\(ok ? "已设置" : "失败 \(detail)")")
        }
    }

    func refreshBattery() {
        guard monitor.isConnected else { return }
        RemoteBattery.read(config: config) { [weak self] level in
            self?.battery = level
            self?.model.battery = level
            Log.write("电量：\(level.map { "\($0)%" } ?? "读不到")")
            self?.render()
        }
    }

    // MARK: 漏键自检
    // 遥控器某个键按下后 0.15 秒内，如果系统里也出现了同一个键的按键事件，说明这个键漏到了当前窗口。
    // 只比对遥控器刚按的那一个键码，其他键盘输入不看、不记。


    func installLeakDetector() {
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let last = self.lastRemoteDown, e.keyCode == last.keyCode,
                  CFAbsoluteTimeGetCurrent() - last.at < 0.15 else { return }
            self.lastRemoteDown = nil
            self.leakCount += 1
            Log.write("漏键：键码 \(e.keyCode) 打到了当前窗口（累计 \(self.leakCount) 次）")
            self.render()
        }
    }

    // MARK: 菜单

    // 菜单只放状态和常用操作，不显示识别出的文字（隐私）。
    func buildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let header = NSHostingView(rootView: MenuHeader(status: menuStatus))
        header.frame = NSRect(origin: .zero, size: MenuHeader.size)
        headerItem.view = header
        menu.addItem(headerItem)
        leakItem.isEnabled = false; menu.addItem(leakItem)
        accessItem.target = self; menu.addItem(accessItem)
        menu.addItem(.separator())
        speechToggle.target = self; menu.addItem(speechToggle)
        launchToggle.target = self; menu.addItem(launchToggle)
        menu.addItem(.separator())
        let wizard = NSMenuItem(title: "逐个识别全部按键…", action: #selector(startWizard), keyEquivalent: "")
        wizard.target = self; menu.addItem(wizard)
        let settings = NSMenuItem(title: "设置…", action: #selector(openAppSettings), keyEquivalent: ",")
        settings.target = self; menu.addItem(settings)
        addUpdateMenuItem(to: menu)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 OpenRemoteVoice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        // 照设计稿：13.5 号字（系统菜单默认 13）。
        menu.font = Theme.nsUI(13.5)
        menu.delegate = self
        statusItem.menu = menu
    }

    /// 设计稿每一项文字都从菜单左边 35 起（留着勾的位置）。macOS 15 的系统菜单文字从 24 起，
    /// 有勾选项时才多留 10 的勾列。给每项一张空图把文字推过去：有勾时 4 宽，没勾时 14 宽，两种情况都落在 34.5。
    private var menuIndent: CGFloat = 0
    private func indentMenuItems() {
        let w: CGFloat = statusItem.menu?.items.contains { $0.state == .on } == true ? 4 : 14
        guard w != menuIndent, let menu = statusItem.menu else { return }
        menuIndent = w
        let image = NSImage(size: NSSize(width: w, height: 14))
        for item in menu.items where !item.isSeparatorItem && item.view == nil { item.image = image }
    }

    func render() {
        let granted = access == .granted
        let symbol: String, tint: NSColor?, title: String
        if monitor.isTalking || mic.isRecording { symbol = "mic.fill"; tint = .systemRed; title = " 正在说话" }
        else if !granted { symbol = "exclamationmark.triangle"; tint = nil; title = "" }
        else if monitor.isConnected { symbol = "av.remote.fill"; tint = nil; title = "" }
        else { symbol = "av.remote"; tint = nil; title = "" }
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "遥控器")
            img?.isTemplate = tint == nil
            button.image = img
            button.contentTintColor = tint
            button.title = title
            button.appearsDisabled = granted && !monitor.isConnected && !monitor.isTalking
        }
        if !granted {
            menuStatus.set("需要“输入监控”权限", .warning)
        } else if openResult != 0 {
            menuStatus.set(String(format: "监听失败（0x%08X）", openResult), .warning)
        } else if monitor.isTalking || mic.isRecording {
            menuStatus.set("正在说话", .recording)
        } else if monitor.isConnected {
            menuStatus.set("已连接 · 电量 " + (battery.map { "\($0)%" } ?? "读取中…"), .connected)
        } else {
            menuStatus.set("未连接 · 按遥控器任意键唤醒", .idle)
        }
        let speechReady = SpeechSettings.config.isComplete
        speechToggle.title = speechReady ? "语音输入" : "语音输入（还没配置好…）"
        speechToggle.state = SpeechSettings.enabled && speechReady ? .on : .off
        launchToggle.state = launch.isOn ? .on : .off
        launchToggle.title = launch.state == .needsApproval ? "登录时自动打开（要在系统设置里允许…）" : "登录时自动打开"
        indentMenuItems()
        leakItem.isHidden = leakCount == 0
        leakItem.title = "⚠️ 检测到按键打到当前窗口 \(leakCount) 次"
        accessItem.isHidden = granted
    }

    /// 菜单里的“语音输入”：配置完整时直接开关；还没配好就打开设置的语音页。
    @objc func toggleSpeech() {
        guard SpeechSettings.config.isComplete else { settingsWindow.show(tab: .speech); return }
        SpeechSettings.enabled.toggle()
        Log.write("语音识别：\(SpeechSettings.enabled ? "开启" : "关闭")（菜单）")
        NotificationCenter.default.post(name: SpeechSettings.changed, object: nil)
        render()
    }

    /// 菜单里的“登录时自动打开”：直接开关系统登录项。系统要求批准时打开登录项设置；失败时打开设置窗口看原因。
    @objc func toggleLaunch() {
        if launch.state == .needsApproval { launch.openSystemSettings(); return }
        launch.set(!launch.isOn)
        if launch.error != nil { settingsWindow.show(tab: .general) }
        else if launch.state == .needsApproval { launch.openSystemSettings() }
        render()
    }

    @objc func startWizard() {
        settingsWindow.show(tab: .remote)
        model.startWizard()
    }

    @objc func openAppSettings() { settingsWindow.show() }

    // MARK: 语音识别
    // 语音只在内存里：按下开始攒，松开后稍等尾包，拼成一段送去识别，然后丢弃。

    func finishRecording(talkSeconds: Double) {
        guard let rec = recording else { return }
        recording = nil
        guard SpeechSettings.active, !rec.isEmpty, talkSeconds >= 0.4 else {      // 没收到声音，或是误触
            if !monitor.isTalking { hud.hide() }
            return
        }
        Log.write(String(format: "语音完整度 %.0f%%（%@）", rec.completeness * 100, rec.completeness >= 0.9 ? "连续拼接" : "按到达时间摆放"))
        // 蓝牙只送来一小部分声音时，认不出字多半是这个原因，提示里直接说怎么恢复。
        let partial = talkSeconds >= 1.2 && rec.completeness < 0.7
        if partial, recoverBluetooth(ratio: rec.completeness) { return }       // 认不出来的，不再送去识别
        recognizeSpeech(wav: rec.wavData(), talkSeconds: talkSeconds,
                        emptyHint: partial ? String(format: "声音只收到 %.0f%%，重开「语音完整传输」", rec.completeness * 100)
                                           : "没听清，离遥控器近一点再说一次")
    }

    // MARK: 按住说话（Mac 麦克风）：长按设成这个动作的键，按住录音、松开识别，和语音键一样打字或放剪贴板。

    func startMicTalk(name: String, via: String) {
        guard SpeechSettings.active else {
            Log.write("「\(name)」\(via)：语音输入没开或识别服务没设置好，不录音")
            hud.showText("先在设置的“语音输入”页设置识别服务", warning: true, seconds: 3)
            return
        }
        switch MicRecorder.permission() {
        case .granted: break
        case .asking:
            Log.write("「\(name)」\(via)：请求麦克风权限")
            hud.showText("请允许使用麦克风，然后再按住一次", warning: true, seconds: 3)
            return
        case .denied:
            Log.write("「\(name)」\(via)：没有麦克风权限")
            hud.showText("需要麦克风权限：系统设置 → 隐私与安全性 → 麦克风", warning: true, seconds: 4)
            return
        }
        if MicRecorder.builtInMicBlockedByLid() {
            Log.write("「\(name)」\(via)：Mac 合着盖，内置麦克风不可用，不录音")
            hud.showText("Mac 合盖后内置麦克风不可用：接外接麦克风，或按住遥控器的语音键说话", warning: true, seconds: 4)
            return
        }
        hud.show()
        if let problem = mic.start(level: { [weak self] in self?.hud.pushLevel($0) }) {
            Log.write("「\(name)」\(via)：\(problem)")
            hud.showText(problem, warning: true, seconds: 3)
            return
        }
        Log.write("「\(name)」\(via)：开始说话（Mac 麦克风）")
        RemoteEvent.post(RemoteEvent.talkBegan, ["source": "mac"])
        render()
    }

    func stopMicTalk(discard: Bool = false) {
        guard mic.isRecording else { return }
        let (seconds, wav) = mic.stop()
        Log.write(String(format: "结束说话 %.2f 秒（Mac 麦克风）", seconds))
        RemoteEvent.post(RemoteEvent.talkEnded, ["seconds": String(format: "%.3f", seconds), "reason": discard ? "disconnected" : "released", "source": "mac"])
        render()
        guard !discard, let wav, seconds >= 0.4 else { hud.hide(); return }
        recognizeSpeech(wav: wav, talkSeconds: seconds, emptyHint: "没听清，再说一次")
    }

    /// 把一段话送去识别；识别出来的字打进当前输入框，没有输入框就放剪贴板。
    func recognizeSpeech(wav: Data, talkSeconds: Double, emptyHint: String) {
        recognizing += 1
        hud.showLoading()
        let started = CFAbsoluteTimeGetCurrent()
        SpeechRecognizer.recognize(wav: wav, config: SpeechSettings.config) { [weak self] result in
            guard let self else { return }
            self.recognizing -= 1
            let took = CFAbsoluteTimeGetCurrent() - started
            switch result {
            case .success(let r) where !r.text.isEmpty:
                Log.write(String(format: "识别成功：%d 个字，耗时 %.2f 秒，置信度 %@", r.text.count, took, r.confidence.map { String(format: "%.2f", $0) } ?? "?"))
                RemoteEvent.post(RemoteEvent.speechRecognized, ["text": r.text, "seconds": String(format: "%.3f", talkSeconds),
                                                               "confidence": r.confidence.map { String(format: "%.2f", $0) } ?? ""])
                // 不判断焦点在哪，直接像键盘一样打进当前应用。只有没"辅助功能"权限、发不出按键时才放剪贴板。
                var detail = ""
                var typed = false
                if SpeechSettings.typeText {
                    if TextTyper.type(r.text) {
                        typed = true
                        detail = "已输入"
                        Log.write("已输入（\(r.text.count) 个字）")
                    } else {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(r.text, forType: .string)
                        detail = "没有辅助功能权限，已复制"
                        Log.write("没有辅助功能权限，已放到剪贴板（\(r.text.count) 个字）")
                    }
                }
                if !self.monitor.isTalking {
                    self.hud.showText(r.text, detail: detail, success: typed,
                                      seconds: typed || detail.isEmpty ? 1.8 : min(8, 3 + Double(r.text.count) * 0.1))
                }
            case .success:
                Log.write(String(format: "识别结果为空，耗时 %.2f 秒", took))
                if !self.monitor.isTalking { self.hud.showText(emptyHint, warning: true, seconds: emptyHint.contains("语音完整传输") ? 5 : 2.5) }
            case .failure(let e):
                Log.write("识别失败：\(e)")
                if !self.monitor.isTalking { self.hud.showText("识别失败：\(e)", warning: true, seconds: 4) }
            }
        }
    }

    @objc func simulate() { Log.write("模拟语音键"); monitor.simulateTalk() }

    @objc func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    @objc func openLog() { NSWorkspace.shared.open(Log.url) }

    func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.7; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

// 只允许一个实例：两个实例会各发一遍事件。
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) {
    exit(0)
}
let app = NSApplication.shared
let mainMenu = NSMenu()
let editItem = NSMenuItem(); mainMenu.addItem(editItem)
let editMenu = NSMenu(title: "编辑")
editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
editMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
editItem.submenu = editMenu
app.mainMenu = mainMenu
let delegate = AppDelegate()
AppDelegate.shared = delegate
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

/// 打开菜单前从系统重新读登录项状态（可能在设置窗口或系统设置里改过）。
extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        launch.refresh()
        render()
    }
}
