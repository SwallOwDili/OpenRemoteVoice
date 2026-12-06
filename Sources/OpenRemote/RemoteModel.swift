import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import RemoteKit

/// 一个实体键按下时做什么。
enum ButtonAction: Codable, Equatable {
    /// 不做任何事（只对外广播事件），也不让它打到当前窗口。
    case none
    /// 交给系统，按它原本的含义处理（方向键就是方向键，音量键就是调音量）。
    case passthrough
    /// 模拟一次键盘快捷键。keyCode 为 nil 表示还没录。
    case keystroke(keyCode: UInt16?, modifiers: UInt, display: String)
    case openApp(path: String)
    case shell(command: String)
    /// Mac 键盘上的功能键（音量、静音、播放控制）：发出和 Mac 键盘一模一样的按键事件，后面全由系统处理。
    case media(MediaKey)
    /// 按住说话，用 Mac 自己的麦克风（只能设成长按：按住录音，松开识别）。遥控器只有语音键带麦克风。
    case talk
    /// 唤起豆包输入法的语音输入（模拟按一下它的语音快捷键，默认是右边的 Option）。
    /// 短按、连按：按一下开始，再按一下结束；长按：按住说话，松开结束。
    case imeVoice

    enum Kind: String, CaseIterable, Identifiable {
        case none, passthrough, media, keystroke, openApp, shell, talk, imeVoice
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return "不做事"
            case .passthrough: return "交给系统"
            case .keystroke: return "快捷键"
            case .openApp: return "打开应用"
            case .shell: return "运行命令"
            case .media: return "音量和播放"
            case .talk: return "用 Mac 麦克风说话"
            case .imeVoice: return "豆包语音输入"
            }
        }
    }

    /// 按住不放时要不要像键盘那样连发。
    var repeatsWhileHeld: Bool {
        if case .media(let k) = self { return k == .volumeUp || k == .volumeDown }
        return false
    }

    var kind: Kind {
        switch self {
        case .none: return .none
        case .passthrough: return .passthrough
        case .keystroke: return .keystroke
        case .openApp: return .openApp
        case .shell: return .shell
        case .media: return .media
        case .talk: return .talk
        case .imeVoice: return .imeVoice
        }
    }

    static func empty(_ kind: Kind) -> ButtonAction {
        switch kind {
        case .none: return .none
        case .passthrough: return .passthrough
        case .keystroke: return .keystroke(keyCode: nil, modifiers: 0, display: "")
        case .openApp: return .openApp(path: "")
        case .shell: return .shell(command: "")
        case .media: return .media(.playPause)
        case .talk: return .talk
        case .imeVoice: return .imeVoice
        }
    }

    var summary: String {
        switch self {
        case .none: return "不做任何事"
        case .passthrough: return "交给系统"
        case .keystroke(_, _, let display): return display.isEmpty ? "快捷键（未录）" : display
        case .openApp(let path): return path.isEmpty ? "打开应用（未选）" : "打开 " + ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        case .shell(let c): return c.isEmpty ? "运行命令（未填）" : "运行命令"
        case .media(let k): return k.title
        case .talk: return "按住说话（Mac 麦克风）"
        case .imeVoice: return "豆包语音输入"
        }
    }
}

/// 同一个键的另外两种按法。短按就是原来的"动作"（存在 buttonActions 里，格式不变）。
/// 长按存在 buttonLongActions；连按按次数存在 buttonMultiActions（连按 2 次、3 次…各一个动作）。
/// 都和 buttonActions 分开存：旧版本只认 buttonActions，新加的键不会影响它。
enum PressKind: String, CaseIterable, Identifiable {
    /// 按住超过 PressTiming.longPress 秒。
    case long
    /// 连着按 N 次：每次松开后 PressTiming.doubleGap 秒内又按下算同一组。
    case double
    var id: String { rawValue }
    var title: String { self == .long ? "长按" : "连按" }
}

enum PressCount {
    /// 连按最多设到 9 次：再多已经数不准了。
    static let max = 9
    static func title(_ n: Int) -> String { "连按 \(n) 次" }
}

/// 判定长按、连按的时间。只有配了长按或连按的键才会用到（其余键按下就执行，不等）。
enum PressTiming {
    /// 长按阈值默认 0.5 秒：比正常点一下长得多（本机日志里 428 次按键，一半按住不到 0.17 秒、九成不到 0.26 秒），不容易误判；
    /// 又和系统按键重复的默认延迟、手机上常见的长按时长相当，按住的人不会觉得等太久。
    static let defaultLong = 0.5
    /// 连按间隔默认 0.45 秒：配了连按的键，单按要多等这么久才执行，所以不能太长；
    /// 但实测用户不着急地连按两下，两下之间隔了 0.41 秒（快速连按是 0.1～0.2 秒），0.3 秒会把它拆成两次短按。
    /// 不跟系统的鼠标双击间隔（默认约 0.5 秒、用户可调到数秒）走，免得单按变得很迟钝。
    static let defaultGap = 0.45
    /// 范围放得很宽，由用户自己定（在"按键手感"页实测后调）。参考：点一下按住约 0.07～0.18 秒，快速连按两下隔约 0.05～0.14 秒；
    /// 蓝牙每 15 毫秒送一次数据，测出来的时间有约 0.015 秒的误差。
    static let longRange = 0.05...2.0
    static let gapRange = 0.01...1.0
    /// 用户在"按键手感"页调过的值存在这两个键（秒）。
    static let longKey = "pressLongSeconds"
    static let gapKey = "pressGapSeconds"

    /// 按住超过这么久算长按。
    static var longPress: Double { value(longKey, defaultLong, longRange) }
    /// 每次松开后这么久之内又按下，算同一组连按。
    static var doubleGap: Double { value(gapKey, defaultGap, gapRange) }

    private static func value(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
        let v = UserDefaults.standard.object(forKey: key) as? Double ?? fallback
        return min(range.upperBound, max(range.lowerBound, v))
    }
}

/// Mac 键盘上的功能键。code 是系统给这类按键的编号（NX_KEYTYPE_*）。
enum MediaKey: String, Codable, CaseIterable, Identifiable {
    case volumeUp, volumeDown, mute, playPause, next, previous
    var id: String { rawValue }
    var title: String {
        switch self {
        case .volumeUp: return "音量加"
        case .volumeDown: return "音量减"
        case .mute: return "静音"
        case .playPause: return "播放 / 暂停"
        case .next: return "下一首"
        case .previous: return "上一首"
        }
    }
    var code: Int {
        switch self {
        case .volumeUp: return 0
        case .volumeDown: return 1
        case .mute: return 7
        case .playPause: return 16
        case .next: return 17
        case .previous: return 18
        }
    }

    /// 发一个和 Mac 键盘完全一样的功能键事件。需要"辅助功能"权限，否则系统会直接丢掉。
    func post(down: Bool, isRepeat: Bool = false) {
        let data1 = (code << 16) | ((down ? 0xA : 0xB) << 8) | (isRepeat ? 1 : 0)
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00),
                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
            .cgEvent?.post(tap: .cghidEventTap)
    }
}

/// 快捷键的显示文字。
enum Shortcut {
    static let special: [UInt16: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 49: "空格", 51: "⌫", 117: "⌦", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "PageUp", 121: "PageDown",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    static func display(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) -> String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + (special[keyCode] ?? (characters?.uppercased()).flatMap { $0.isEmpty ? nil : $0 } ?? "键码 \(keyCode)")
    }
}

/// 遥控器的实时状态 + 按键校准与映射。界面直接观察它；主程序把遥控器的事件喂进来。
final class RemoteModel: ObservableObject {
    static let shared = RemoteModel()
    let base = RemoteConfig.tmallM17S
    private let d = UserDefaults.standard

    /// 校准结果：实体键 → 信号。没有的键 = 未校准。
    @Published private(set) var bindings: [String: RemoteKey]
    @Published private(set) var actions: [String: ButtonAction]
    /// 长按的动作。没有的键 = 没设置，按键行为和以前完全一样。
    @Published private(set) var longActions: [String: ButtonAction] = [:]
    /// 连按 N 次的动作：键 → 次数（≥ 2）→ 动作。没有的键 = 没设置。
    @Published private(set) var multiActions: [String: [Int: ButtonAction]] = [:]
    @Published private(set) var pressed: Set<RemoteKey> = []
    @Published var connected = false
    @Published var battery: Int?
    @Published var selected = "ok"
    /// 正在等用户按遥控器的那个实体键。
    @Published private(set) var calibrating: String?
    @Published private(set) var wizardRemaining = 0
    @Published private(set) var lastEvent = ""
    /// 最近一次按下的实体键（界面上的"按下"图例用）。
    @Published private(set) var lastPressed: String?
    /// 最近识别出的一次按法（"短按""长按""连按 3 次"）。serial 每次加一，同样的按法再来一次界面也会刷新。
    /// 按键手感页用：最近每一下按键的按下、松开时间（CFAbsoluteTime）。只记时间和键名，最多 80 条。
    struct PressStamp: Equatable { let id: String; let down: Double; var up: Double? }
    @Published private(set) var pressLog: [PressStamp] = []
    func clearPressLog() { pressLog.removeAll() }
    private func stamp(_ id: String, down: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        if down {
            pressLog.append(PressStamp(id: id, down: now))
            if pressLog.count > 80 { pressLog.removeFirst(pressLog.count - 80) }
        } else if let i = pressLog.lastIndex(where: { $0.id == id && $0.up == nil }) {
            pressLog[i].up = now
        } else {
            pressLog.append(PressStamp(id: id, down: now, up: now))       // 只在松手时发信号的键（菜单）
        }
    }

    struct Recognized: Equatable { let id: String; let text: String; let serial: Int }
    @Published private(set) var lastRecognized: Recognized?
    /// 最近收到、但没绑到任何实体键上的信号。
    @Published private(set) var unknownKey: RemoteKey?
    /// 校准或映射变了：主程序要更新说话键和按键拦截。
    var onChanged: (() -> Void)?

    private var queue: [String] = []
    /// 校准时按下的键：松开之前的事件都不当作正常按键处理。
    private(set) var swallowed: Set<RemoteKey> = []

    private init() {
        var b = base.bindings
        if let saved = d.dictionary(forKey: "buttonBindings") as? [String: String] {
            for button in base.buttons {
                guard let v = saved[button.id] else { continue }
                if let key = RemoteKey(id: v) { b[button.id] = key } else { b[button.id] = nil }
            }
        }
        bindings = b
        var a: [String: ButtonAction] = [:]
        if let data = d.data(forKey: "buttonActions"), let saved = try? JSONDecoder().decode([String: ButtonAction].self, from: data) { a = saved }
        actions = a
        if let data = d.data(forKey: "buttonLongActions"), let saved = try? JSONDecoder().decode([String: ButtonAction].self, from: data) {
            longActions = saved
        }
        // 连按：存成 { 键: { "2": 动作, "3": 动作 } }（JSON 的键只能是字符串）。
        if let data = d.data(forKey: "buttonMultiActions"),
           let saved = try? JSONDecoder().decode([String: [String: ButtonAction]].self, from: data) {
            multiActions = saved.mapValues { Dictionary(uniqueKeysWithValues: $0.compactMap { k, v in Int(k).map { ($0, v) } }) }
        } else if let data = d.data(forKey: "buttonDoubleActions"),
                  let saved = try? JSONDecoder().decode([String: ButtonAction].self, from: data) {
            // 之前的版本只有"连按两下"，存在 buttonDoubleActions：读进来当作连按 2 次，下次保存时换成新格式。
            multiActions = saved.mapValues { [2: $0] }
        }
    }

    // MARK: 查询

    var config: RemoteConfig { var c = base; c.bindings = bindings; return c }

    func button(for key: RemoteKey) -> RemoteButton? { config.button(for: key) }
    func isPressed(_ id: String) -> Bool { bindings[id].map { pressed.contains($0) } ?? false }
    func isDefaultBinding(_ id: String) -> Bool { bindings[id] == base.button(id: id)?.defaultKey }

    func action(for id: String) -> ButtonAction {
        if let a = actions[id] { return a }
        // 默认：音量键当作 Mac 键盘的音量键，其余键不做事。
        // （这支遥控器的音量键发的是键盘类的 128/129，macOS 不拿它调音量，"交给系统"没有效果。）
        switch id {
        case "volUp": return .media(.volumeUp)
        case "volDown": return .media(.volumeDown)
        default: return .none
        }
    }

    /// 这个键能不能设这种按法。语音键固定按住说话；只在松手时才发信号的键（菜单）看不出按了多久，
    /// 按住它发出的是语音键的信号，所以不能设长按。其余键都能设。
    /// "交给系统"的键设了长按或连按后改成拦截：App 判断按法，短按时自己模拟这个键对应的 Mac 按键（systemKeystroke）。
    func supports(_ kind: PressKind, for id: String) -> Bool {
        guard id != base.talkButtonID, let b = base.button(id: id) else { return false }
        return kind == .double || b.holdDetectable
    }

    /// 遥控器键盘信号（键盘页用途）→ Mac 键码。"交给系统"的键被拦下来后，短按靠它模拟原来的按键；漏键自检也用它。
    /// 101 是"应用/菜单"键（kVK_ContextualMenu）。电源 102、M 114 这类在 Mac 键盘上没有对应的键。
    static let macKeyCodes: [Int: UInt16] = [40: 36, 41: 53, 79: 124, 80: 123, 81: 125, 82: 126, 74: 115, 101: 110]

    /// "交给系统"的键被拦下来时，短按要模拟的 Mac 按键。nil = 没有对应的 Mac 按键。
    func systemKeystroke(_ id: String) -> ButtonAction? {
        guard let key = bindings[id], key.page == 7, let code = Self.macKeyCodes[key.usage] else { return nil }
        return .keystroke(keyCode: code, modifiers: 0, display: "")
    }

    /// 设了长按或连按（生效的）。
    func hasPressSettings(_ id: String) -> Bool { longAction(id) != nil || !multiAction(id).isEmpty }

    /// 设置里保存的长按动作（不管当前能不能生效，界面用）。
    func savedLong(_ id: String) -> ButtonAction? { longActions[id] }
    /// 实际生效的长按动作。nil = 没设置或这个键不支持。
    func longAction(_ id: String) -> ButtonAction? { supports(.long, for: id) ? longActions[id] : nil }

    /// 设置里保存的连按动作（次数 → 动作）。
    func savedMulti(_ id: String) -> [Int: ButtonAction] { multiActions[id] ?? [:] }
    /// 实际生效的连按动作。空 = 没设置或这个键不支持。
    func multiAction(_ id: String) -> [Int: ButtonAction] { supports(.double, for: id) ? savedMulti(id) : [:] }

    /// 这个键有没有生效的长按 / 连按设置（行尾的"+长按、连按"用）。
    func hasPress(_ kind: PressKind, for id: String) -> Bool {
        kind == .long ? longAction(id) != nil : !multiAction(id).isEmpty
    }

    /// 设置页一行（一个键）显示时用到的全部数据。只有它变了，那一行才重算。
    struct RowState: Equatable {
        let selected: Bool
        let pressed: Bool
        let binding: RemoteKey?
        let isDefaultBinding: Bool
        let calibrating: Bool
        let action: ButtonAction
        let long: ButtonAction?
        let multi: [Int: ButtonAction]
        let supported: [Bool]               // PressKind.allCases 顺序：支不支持长按、连按
        let accessibility: Bool
    }
    func rowState(_ id: String) -> RowState {
        RowState(selected: selected == id, pressed: isPressed(id), binding: bindings[id], isDefaultBinding: isDefaultBinding(id),
                 calibrating: calibrating == id, action: action(for: id),
                 long: savedLong(id), multi: savedMulti(id), supported: PressKind.allCases.map { supports($0, for: id) },
                 accessibility: ActionRunner.accessibilityGranted)
    }

    /// 需要拦截（不让系统处理）的信号。说话键本身不产生可见输入，不拦。
    var blockedKeys: [RemoteKey] {
        base.buttons.compactMap { b in
            guard b.id != base.talkButtonID, action(for: b.id) != .passthrough || hasPressSettings(b.id) else { return nil }
            return bindings[b.id]
        }
    }

    // MARK: 修改

    func setAction(_ action: ButtonAction, for id: String) {
        guard self.action(for: id) != action else { return }
        actions[id] = action
        if let data = try? JSONEncoder().encode(actions) { d.set(data, forKey: "buttonActions") }
        onChanged?()
    }

    /// 长按。nil = 清掉（回到和以前一样）。
    func setLong(_ action: ButtonAction?, for id: String) {
        guard savedLong(id) != action else { return }
        longActions[id] = action
        if longActions.isEmpty { d.removeObject(forKey: "buttonLongActions") }
        else if let data = try? JSONEncoder().encode(longActions) { d.set(data, forKey: "buttonLongActions") }
        onChanged?()
    }

    /// 连按 count 次。nil = 清掉这个次数。
    func setMulti(_ action: ButtonAction?, count: Int, for id: String) {
        guard (2...PressCount.max).contains(count), savedMulti(id)[count] != action else { return }
        var m = savedMulti(id)
        m[count] = action
        multiActions[id] = m.isEmpty ? nil : m
        let out = multiActions.mapValues { Dictionary(uniqueKeysWithValues: $0.map { (String($0.key), $0.value) }) }
        if out.isEmpty { d.removeObject(forKey: "buttonMultiActions") }
        else if let data = try? JSONEncoder().encode(out) { d.set(data, forKey: "buttonMultiActions") }
        d.removeObject(forKey: "buttonDoubleActions")          // 旧格式已经并进来了
        onChanged?()
    }

    private func saveBindings() {
        // 未校准的键存成空字符串，和"没存过（用默认）"区分开。
        d.set(Dictionary(uniqueKeysWithValues: base.buttons.map { ($0.id, bindings[$0.id]?.id ?? "") }), forKey: "buttonBindings")
        onChanged?()
    }

    func resetBindings() {
        cancelCalibration()
        bindings = base.bindings
        d.removeObject(forKey: "buttonBindings")
        onChanged?()
    }

    func calibrate(_ id: String) { queue = []; wizardRemaining = 0; calibrating = id; selected = id }

    func startWizard() {
        queue = base.buttons.map(\.id)
        advance()
    }

    func skipCalibration() { advance() }

    func cancelCalibration() { queue = []; wizardRemaining = 0; calibrating = nil }

    private func advance() {
        if queue.isEmpty { calibrating = nil; wizardRemaining = 0; return }
        let next = queue.removeFirst()
        wizardRemaining = queue.count + 1
        calibrating = next
        selected = next
    }

    // MARK: 事件入口

    /// 遥控器的每个按键事件都先到这里。返回 true 表示这个事件被校准用掉了，不要再当正常按键处理。
    func keyEvent(_ key: RemoteKey, down: Bool) -> Bool {
        showPress(key, down: down)
        if !down, swallowed.remove(key) != nil { return true }
        if let slot = calibrating {
            guard down else { return true }
            swallowed.insert(key)
            for (id, k) in bindings where k == key && id != slot { bindings[id] = nil }   // 一个信号只能属于一个键
            bindings[slot] = key
            unknownKey = nil
            lastEvent = "已校准「\(base.button(id: slot)?.title ?? slot)」→ \(key.id)"
            saveBindings()
            advance()
            return true
        }
        if let b = button(for: key) {
            // 按实体键只亮、不改正在编辑的键：按下和选中是两件事。
            if down { lastPressed = b.id }
            stamp(b.id, down: down)
            lastEvent = "\(b.title) \(down ? "按下" : "松开")"
        } else {
            if down { unknownKey = key }
            lastEvent = "未绑定的信号 \(key.id) \(down ? "按下" : "松开")"
        }
        return false
    }

    /// 界面上的"按下"至少亮 0.18 秒：有的键（短按菜单）按下和松开的信号几乎同时到，不这样就看不见。
    private var pressStamp: [RemoteKey: Double] = [:]
    private func showPress(_ key: RemoteKey, down: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        if down { pressStamp[key] = now; pressed.insert(key); return }
        guard let at = pressStamp[key] else { pressed.remove(key); return }
        let remaining = 0.18 - (now - at)
        if remaining <= 0 { pressed.remove(key); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
            guard let self, self.pressStamp[key] == at else { return }      // 期间又按了一次，交给那一次处理
            self.pressed.remove(key)
        }
    }

    func recognized(_ id: String, _ text: String) {
        lastRecognized = Recognized(id: id, text: text, serial: (lastRecognized?.serial ?? 0) + 1)
    }

    func disconnected() { pressed.removeAll(); swallowed.removeAll() }
}

/// 执行按键映射的动作。
enum ActionRunner {
    /// 能不能向系统发按键事件（"辅助功能"权限）。
    static var accessibilityGranted: Bool { CGPreflightPostEventAccess() }
    enum Phase { case down, repeating, up }
    private static var askedThisLaunch = false

    /// 弹出系统的"辅助功能"授权请求（模拟键盘输入需要它）。
    static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    /// 返回 nil 表示已执行；否则是没执行的原因。功能键关心 repeating / up；快捷键关心 repeating（长按连发）；其余动作只在按下时执行。
    static func run(_ action: ButtonAction, phase: Phase = .down) -> String? {
        if case .media(let key) = action {
            if accessibilityGranted { key.post(down: phase != .up, isRepeat: phase == .repeating); return nil }
            // 没有权限：音量用近似的办法顶上（自己改音量 + 显示系统图标），其余功能键做不了。
            if phase == .up { return nil }
            if !askedThisLaunch { askedThisLaunch = true; requestAccessibility() }
            guard key == .volumeUp || key == .volumeDown else { return "需要“辅助功能”权限才能发出这个功能键" }
            guard let v = SystemVolume.adjust(by: key == .volumeUp ? SystemVolume.step : -SystemVolume.step) else { return "当前输出设备不能调音量" }
            _ = SystemOSD.showVolume(v)
            return nil
        }
        // 快捷键只有长按时才会连发（每次完整发一遍按下 + 松开）。
        guard phase == .down || (phase == .repeating && action.kind == .keystroke) else { return nil }
        switch action {
        case .none, .passthrough, .media, .talk: return nil      // 按住说话由 AppDelegate 处理
        case .imeVoice: return ImeVoice.press()
        case .keystroke(let code, let modifiers, _):
            guard let code else { return "快捷键还没录" }
            guard accessibilityGranted else { requestAccessibility(); return "需要“辅助功能”权限才能模拟按键" }
            let m = NSEvent.ModifierFlags(rawValue: modifiers)
            var flags: CGEventFlags = []
            if m.contains(.command) { flags.insert(.maskCommand) }
            if m.contains(.option) { flags.insert(.maskAlternate) }
            if m.contains(.control) { flags.insert(.maskControl) }
            if m.contains(.shift) { flags.insert(.maskShift) }
            let src = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { return "创建按键事件失败" }
                e.flags = flags
                e.post(tap: .cghidEventTap)
            }
            return nil
        case .openApp(let path):
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return "应用不存在" }
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
            return nil
        case .shell(let command):
            guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "命令是空的" }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", command]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return "命令启动失败：\(error.localizedDescription)" }
            return nil
        }
    }
}

/// Mac 当前输出设备的音量（0～1）。不需要任何权限。
enum SystemVolume {
    /// 和键盘音量键一样，一格是 1/16。
    static let step: Float = 1.0 / 16

    private static func outputDevice() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    private static var volumeAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                                  mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    static var current: Float? {
        guard let dev = outputDevice() else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(dev, &volumeAddress, 0, nil, &size, &v) == noErr else { return nil }
        return v
    }

    /// 调整音量，返回调整后的值；输出设备不支持调音量时返回 nil。
    @discardableResult static func adjust(by delta: Float) -> Float? {
        guard let dev = outputDevice(), let now = current else { return nil }
        var v = Float32(min(1, max(0, now + delta)))
        guard AudioObjectSetPropertyData(dev, &volumeAddress, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr else { return nil }
        return v
    }
}

/// 系统自带的那个音量图标（屏幕中间的喇叭 + 16 格）。
/// 系统没有公开的接口来显示它，这里调的是系统私有框架 OSD.framework；哪天系统改了，show 会返回 false，调用方退回自己的浮窗。
enum SystemOSD {
    private static let manager: NSObject? = {
        guard Bundle(path: "/System/Library/PrivateFrameworks/OSD.framework")?.load() == true,
              let cls = NSClassFromString("OSDManager") as? NSObject.Type else { return nil }
        return cls.perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject
    }()

    /// volume：0～1。显示成功返回 true。
    static func showVolume(_ volume: Float) -> Bool {
        let sel = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
        guard let manager, manager.responds(to: sel), let imp = manager.method(for: sel) else { return false }
        typealias Show = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
        let filled = UInt32((volume * 16).rounded())
        // 图片 3 = 喇叭，4 = 喇叭带斜杠（音量为 0 时）。
        unsafeBitCast(imp, to: Show.self)(manager, sel, filled == 0 ? 4 : 3, CGMainDisplayID(), 0x1F4, 1000, filled, 16, false)
        return true
    }
}

/// 把一段文字输入到当前光标所在的位置（像键盘打出来一样，不经过剪贴板）。需要"辅助功能"权限。
enum TextTyper {
    /// 成功发出返回 true；没有权限返回 false。
    static func type(_ text: String) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        let src = CGEventSource(stateID: .combinedSessionState)
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            var n = min(20, units.count - i)                                    // 一个事件最多带 20 个字符
            if i + n < units.count, UTF16.isLeadSurrogate(units[i + n - 1]) { n -= 1 }   // 不把一个字拆成两半
            let chunk = Array(units[i..<(i + n)])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { return false }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e.post(tap: .cghidEventTap)
            }
            i += n
            usleep(3000)                                                        // 给接收方一点时间，避免长句子丢字
        }
        return true
    }
}

/// 豆包输入法的语音输入。豆包用一个全局快捷键唤起语音（默认是右边的 Option）：按一下开始听写，再按一下结束、把字打进当前输入框。
/// 这里模拟按一下这个键（按下 + 松开）。按住期间模拟一直按着没有用：豆包把它当成按了一下，松开不会结束。
/// 用的是 Mac 的麦克风，识别和打字都由豆包自己完成；OpenRemote 不碰声音和文字。
enum ImeVoice {
    static let bundleID = "com.bytedance.inputmethod.doubaoime"
    static let rightOption: CGKeyCode = 61

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Input Methods/DoubaoIme.app")
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
    /// 豆包在运行（它是输入法，开机登录后由系统拉起；用户没把它加进输入法时不在运行）。
    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    /// 返回 nil 表示已发出；否则是原因。
    @discardableResult static func press() -> String? {
        guard isInstalled else { return "没有安装豆包输入法" }
        guard isRunning else { return "豆包输入法没在运行：先在系统设置 → 键盘 → 输入法里添加它" }
        guard CGPreflightPostEventAccess() else { ActionRunner.requestAccessibility(); return "需要“辅助功能”权限才能模拟按键" }
        let src = CGEventSource(stateID: .hidSystemState)
        // 右 Option：通用的 Option 标志 + 右边那个键的设备标志（0x40）。豆包靠后者分左右。
        let flags = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40)
        guard let d = CGEvent(keyboardEventSource: src, virtualKey: rightOption, keyDown: true),
              let u = CGEvent(keyboardEventSource: src, virtualKey: rightOption, keyDown: false) else { return "创建按键事件失败" }
        d.type = .flagsChanged; d.flags = flags
        u.type = .flagsChanged; u.flags = []
        d.post(tap: .cghidEventTap)
        // 像手指按一下那样停一小会儿再松开（太快豆包可能不认）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { u.post(tap: .cghidEventTap) }
        return nil
    }
}
