import Foundation

/// 一个按键信号：HID 用途页 / 用途。
public struct RemoteKey: Hashable, Sendable {
    public let page: Int
    public let usage: Int
    public init(page: Int, usage: Int) { self.page = page; self.usage = usage }
    /// 从 "页/用途" 还原。
    public init?(id: String) {
        let p = id.split(separator: "/")
        guard p.count == 2, let a = Int(p[0]), let b = Int(p[1]) else { return nil }
        self.init(page: a, usage: b)
    }
    public var id: String { "\(page)/\(usage)" }
}

/// 遥控器上的一个实体键。defaultKey 是出厂对应的信号，可以被校准结果覆盖。
public struct RemoteButton: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let defaultKey: RemoteKey
    /// 这个键在实物上的特别之处（比如要长按），界面上原样显示。
    public let note: String?
    /// 能不能分辨"按住"。有的键要到松手才发出信号（按下和松开几乎同时到），App 看不出按了多久，就不能设长按。
    public let holdDetectable: Bool
    public init(id: String, title: String, defaultKey: RemoteKey, note: String? = nil, holdDetectable: Bool = true) {
        self.id = id; self.title = title; self.defaultKey = defaultKey; self.note = note; self.holdDetectable = holdDetectable
    }
}

/// 一支遥控器的全部"型号相关"参数。换遥控器只需要换这份配置。
public struct RemoteConfig: Sendable {
    public var vendorID: Int
    public var productID: Int
    public var buttons: [RemoteButton]
    /// 按住说话的那个实体键。
    public var talkButtonID: String
    /// 实体键 → 信号。默认取各键的 defaultKey，校准后由调用方覆盖。没有的键表示"未校准"。
    public var bindings: [String: RemoteKey]
    /// 语音数据的报告号。
    public var voiceReportIDs: Set<UInt32>
    /// 标准键盘报告的报告号。设了就直接解析这份报告来得到键盘类的按键；nil 表示用系统拆好的事件。
    public var keyboardReportID: UInt32?

    public init(vendorID: Int, productID: Int, buttons: [RemoteButton], talkButtonID: String, voiceReportIDs: Set<UInt32>,
                keyboardReportID: UInt32? = nil) {
        self.keyboardReportID = keyboardReportID
        self.vendorID = vendorID; self.productID = productID; self.buttons = buttons
        self.talkButtonID = talkButtonID; self.voiceReportIDs = voiceReportIDs
        self.bindings = Dictionary(uniqueKeysWithValues: buttons.map { ($0.id, $0.defaultKey) })
    }

    /// 天猫魔盒 M17S（电视盒子）配的蓝牙语音遥控器（蓝牙名 alibaba，固件 RC161）。
    /// 实物布局：顶部电源、M；方向环 + 中间 OK；主页、返回、菜单/语音合一键；竖着的音量条（上 + 下 −）。
    /// 语音、菜单、方向键、OK 的默认信号实测过；全部 13 个键的默认信号都用实物按过一遍。音量键发的是键盘类的 128/129，不是多媒体类。
    public static let tmallM17S = RemoteConfig(
        vendorID: 0x00D2, productID: 0x0580,
        buttons: [
            RemoteButton(id: "power", title: "电源", defaultKey: RemoteKey(page: 7, usage: 102)),
            RemoteButton(id: "m", title: "M", defaultKey: RemoteKey(page: 7, usage: 114)),
            RemoteButton(id: "up", title: "上", defaultKey: RemoteKey(page: 7, usage: 82)),
            RemoteButton(id: "down", title: "下", defaultKey: RemoteKey(page: 7, usage: 81)),
            RemoteButton(id: "left", title: "左", defaultKey: RemoteKey(page: 7, usage: 80)),
            RemoteButton(id: "right", title: "右", defaultKey: RemoteKey(page: 7, usage: 79)),
            RemoteButton(id: "ok", title: "OK", defaultKey: RemoteKey(page: 7, usage: 40)),
            RemoteButton(id: "home", title: "主页", defaultKey: RemoteKey(page: 7, usage: 74)),
            RemoteButton(id: "back", title: "返回", defaultKey: RemoteKey(page: 7, usage: 41)),
            RemoteButton(id: "menu", title: "菜单", defaultKey: RemoteKey(page: 7, usage: 101),
                         note: "实物上菜单和语音是同一个键：短按是菜单（松手时才发出信号），长按是语音。",
                         holdDetectable: false),
            RemoteButton(id: "voice", title: "语音", defaultKey: RemoteKey(page: 7, usage: 115),
                         note: "实物上菜单和语音是同一个键：长按是语音，短按是菜单。校准时请按住不放约 1 秒。"),
            RemoteButton(id: "volUp", title: "音量+", defaultKey: RemoteKey(page: 7, usage: 128)),
            RemoteButton(id: "volDown", title: "音量−", defaultKey: RemoteKey(page: 7, usage: 129)),
        ],
        talkButtonID: "voice",
        voiceReportIDs: [6, 7, 8],
        keyboardReportID: 1
    )

    public var talkKey: RemoteKey? { bindings[talkButtonID] }
    public func button(id: String) -> RemoteButton? { buttons.first { $0.id == id } }
    public func button(for key: RemoteKey) -> RemoteButton? {
        guard let id = bindings.first(where: { $0.value == key })?.key else { return nil }
        return button(id: id)
    }
    public func name(of key: RemoteKey) -> String { button(for: key)?.title ?? key.id }
}
