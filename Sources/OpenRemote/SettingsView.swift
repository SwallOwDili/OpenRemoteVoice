import AVFoundation
import AppKit
import RemoteKit
import SwiftUI

// MARK: - 视觉规范
// 系统设置式的窗口：左边浮起的侧栏（设备卡 + 三项导航），右边大标题 + 分组列表。
// 颜色只用系统色，每种只表达一件事：
//   琥珀 = 实体键此刻按下；蓝 = 正在编辑的键、开关、主按钮；红 = 电源与录音；绿 = 已连接、已授权、已完成。

enum Theme {
    /// 浅色、深色各一个值。
    static func dyn(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    private static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }
    private static func black(_ a: CGFloat) -> NSColor { NSColor(white: 0, alpha: a) }
    private static func white(_ a: CGFloat) -> NSColor { NSColor(white: 1, alpha: a) }

    static let accent = Color(nsColor: .systemBlue)
    static let amber = Color(nsColor: .systemOrange)
    static let green = Color(nsColor: .systemGreen)
    static let red = Color(nsColor: .systemRed)
    /// 琥珀色用作文字时：浅色下压暗保证对比度。
    static let amberInk = dyn(rgb(0xB35F00), rgb(0xFFB340))

    // 有颜色的半透明底：浏览器（设计稿）在 sRGB 里混合，macOS 在显示器色彩空间里混合，
    // 同一个 rgba 叠出来会偏（深色下琥珀底蓝通道差 8）。这些底色下面是什么都是确定的，
    // 所以按设计稿的 rgba 在 sRGB 里先叠好，直接用不透明色。
    private struct RGB { var r, g, b: CGFloat }
    private static func hex(_ v: UInt32) -> RGB { RGB(r: CGFloat(v >> 16 & 0xFF), g: CGFloat(v >> 8 & 0xFF), b: CGFloat(v & 0xFF)) }
    /// 不透明底 bg 上叠一层 top（透明度 a）。
    private static func over(_ top: RGB, _ a: CGFloat, _ bg: RGB) -> RGB {
        RGB(r: bg.r + (top.r - bg.r) * a, g: bg.g + (top.g - bg.g) * a, b: bg.b + (top.b - bg.b) * a)
    }
    private static func over(_ top: UInt32, _ a: CGFloat, _ bg: RGB) -> RGB { over(hex(top), a, bg) }
    /// CSS color-mix(in srgb, x p, y)：按预乘透明度混合，返回颜色和透明度。
    private static func mix(_ x: RGB, _ xa: CGFloat, _ p: CGFloat, _ y: RGB, _ ya: CGFloat) -> (RGB, CGFloat) {
        let a = xa * p + ya * (1 - p)
        let f = { (u: CGFloat, v: CGFloat) in (u * xa * p + v * ya * (1 - p)) / a }
        return (RGB(r: f(x.r, y.r), g: f(x.g, y.g), b: f(x.b, y.b)), a)
    }
    private static func ns(_ c: RGB) -> NSColor { NSColor(srgbRed: c.r / 255, green: c.g / 255, blue: c.b / 255, alpha: 1) }

    private struct Palette {
        let win: RGB, group: RGB, groupA: CGFloat, live: RGB, liveA: CGFloat, accent: RGB, accentSoftA: CGFloat, accentLineA: CGFloat, sep: RGB, sepA: CGFloat
        var groupBG: RGB { over(group, groupA, win) }
        var liveRow: RGB { over(live, liveA, groupBG) }            // .row.live：分组底上
        var liveRing: RGB { over(live, liveA, liveRow) }           // 按下键标外的 3 px 光圈：叠在琥珀行上
        var liveHalo: RGB { over(live, liveA, win) }               // 图例圆点外的光圈：窗口底上
        var selBlock: RGB { over(accent, accentSoftA, groupBG) }   // .selblk
        var selLine: RGB { over(accent, accentLineA, selBlock) }   // 选中块 1 px 内描边
        var selDivider: RGB {                                      // .erow 分隔线：color-mix(accent 18%, sep)
            let (c, a) = mix(accent, 1, 0.18, sep, sepA)
            return over(c, a, selBlock)
        }
    }
    private static let light = Palette(win: hex(0xFFFFFF), group: hex(0x000000), groupA: 0.035, live: hex(0xFF9500), liveA: 0.13,
                                       accent: hex(0x007AFF), accentSoftA: 0.085, accentLineA: 0.32, sep: hex(0x3C3C43), sepA: 0.12)
    private static let dark = Palette(win: hex(0x1E1E20), group: hex(0xFFFFFF), groupA: 0.05, live: hex(0xFF9F0A), liveA: 0.16,
                                      accent: hex(0x0A84FF), accentSoftA: 0.17, accentLineA: 0.5, sep: hex(0xFFFFFF), sepA: 0.09)
    private static func pair(_ k: KeyPath<Palette, RGB>) -> Color { dyn(ns(light[keyPath: k]), ns(dark[keyPath: k])) }

    static let liveBG = pair(\.liveRow)
    static let liveRing = pair(\.liveRing)
    static let liveHalo = pair(\.liveHalo)
    static let accentSoft = pair(\.selBlock)
    static let accentLine = pair(\.selLine)
    static let selDivider = pair(\.selDivider)

    static let window = dyn(.white, rgb(0x1E1E20))
    static let sideTop = dyn(rgb(0xF7F7F9), rgb(0x2A2A2D))
    static let sideBottom = dyn(rgb(0xF2F2F5), rgb(0x262629))
    static let sideEdge = dyn(black(0.07), white(0.10))
    static let group = dyn(black(0.035), white(0.05))
    static let fill = dyn(black(0.06), white(0.10))
    static let fill2 = dyn(black(0.04), white(0.06))
    static let selection = dyn(black(0.075), white(0.10))
    static let chip = dyn(black(0.055), white(0.08))
    static let separator = dyn(rgb(0x3C3C43, 0.12), white(0.09))
    static let text3 = Color(nsColor: .tertiaryLabelColor)
    static let kbd = dyn(.white, white(0.14))
    static let knob = dyn(.white, white(0.32))

    static let mono = Font.system(size: 11.5, design: .monospaced)

    /// 界面字体：拉丁字母用系统字体（SF），中文用苹方。
    /// 系统字体自带的中文回退比苹方窄约 5%，和设计稿（浏览器里直接用苹方）对不上，所以显式指定回退。
    /// 同一个字号、字重只造一次：界面每次刷新都会要字体，现造一个要好几步（见下），点键切换时会明显拖慢。
    private static var nsFonts: [String: NSFont] = [:]
    private static var fonts: [String: Font] = [:]
    static func nsUI(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let key = "\(size)/\(weight.rawValue)"
        if let f = nsFonts[key] { return f }
        let f = makeFont(size, weight)
        nsFonts[key] = f
        return f
    }
    private static func makeFont(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let pingFang = weight.rawValue >= NSFont.Weight.semibold.rawValue ? "PingFangSC-Semibold"
            : weight.rawValue >= NSFont.Weight.medium.rawValue ? "PingFangSC-Medium" : "PingFangSC-Regular"
        let d = base.fontDescriptor.addingAttributes([.cascadeList: [NSFontDescriptor(name: pingFang, size: size)]])
        return NSFont(descriptor: d, size: size) ?? base
    }
    static func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> Font {
        let key = "\(size)/\(weight.rawValue)"
        if let f = fonts[key] { return f }
        let f = Font(nsUI(size, weight) as CTFont)
        fonts[key] = f
        return f
    }
}

/// 每个实体键在界面上用的图形（SF Symbols）。没有的键直接写字。
enum KeyGlyph {
    static func symbol(_ id: String) -> String? {
        switch id {
        case "power": return "power"
        case "up": return "chevron.up"
        case "down": return "chevron.down"
        case "left": return "chevron.left"
        case "right": return "chevron.right"
        case "home": return "house"
        case "back": return "arrow.uturn.backward"
        case "menu": return "line.3.horizontal"
        case "voice": return "mic"
        case "volUp": return "plus"
        case "volDown": return "minus"
        default: return nil
        }
    }
}

// MARK: - 窗口

final class SettingsWindowController: NSWindowController {
    enum Tab: String, CaseIterable {
        case remote, timing, speech, general, about
        var title: String {
            switch self {
            case .remote: return "按键"
            case .timing: return "按键手感"
            case .speech: return "语音输入"
            case .general: return "权限与日志"
            case .about: return "关于"
            }
        }
        var symbol: String {
            switch self {
            case .remote: return "av.remote"
            case .timing: return "timer"
            case .speech: return "waveform"
            case .general: return "checkmark.shield"
            case .about: return "info.circle"
            }
        }
    }
    private let nav = SettingsNav()

    convenience init(onSpeechSaved: @escaping () -> Void) {
        let size = NSSize(width: 1180, height: 760)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "OpenRemoteVoice"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true            // 红绿灯浮在侧栏左上角
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        self.init(window: w)
        w.contentViewController = NSHostingController(rootView: SettingsRoot(nav: nav, model: .shared, onSpeechSaved: onSpeechSaved))
        w.setContentSize(size)
        w.contentMinSize = NSSize(width: 1140, height: 620)
        w.center()
        // 红绿灯放进侧栏的左上角（设计稿：圆心 x 30/50/70、距顶 26）。系统在改尺寸、全屏切换后会把它们摆回去，所以每次都重摆。
        for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in self?.placeTrafficLights() }
        }
        placeTrafficLights()
    }

    private func placeTrafficLights() {
        guard let w = window, !w.styleMask.contains(.fullScreen) else { return }
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        guard let titlebar = w.standardWindowButton(.closeButton)?.superview, let container = titlebar.superview else { return }
        // 标题栏容器加高到 44，按钮才能放到距顶 26 的位置而不被裁掉。
        let height: CGFloat = 44
        container.frame = NSRect(x: container.frame.minX, y: w.frame.height - height, width: container.frame.width, height: height)
        titlebar.frame = container.bounds
        for (i, type) in types.enumerated() {
            guard let b = w.standardWindowButton(type) else { continue }
            let center = CGPoint(x: 30 + CGFloat(i) * 20, y: 26)
            b.setFrameOrigin(NSPoint(x: center.x - b.frame.width / 2, y: height - center.y - b.frame.height / 2))
        }
    }

    func show(tab: Tab? = nil) {
        if let tab { nav.tab = tab }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        placeTrafficLights()
        // 不让光标自动落进第一个输入框（否则一打开语音页，密钥就被全选高亮）。
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
    }
}

final class SettingsNav: ObservableObject {
    @Published var tab = SettingsWindowController.Tab.remote
}

struct SettingsRoot: View {
    @ObservedObject var nav: SettingsNav
    /// 不订阅：侧栏、按键页自己订阅。这里订阅的话，每按一下键、每选一个键，三页（包括看不见的两页）都要整体重新排版，点键切换会卡。
    let model: RemoteModel
    let onSpeechSaved: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(nav: nav, model: model).frame(width: 206).padding(8)
            // 三页都留在界面树里：切走再回来，没保存的输入还在。
            ZStack {
                page(.remote) { KeysPane(model: model, nav: nav) }
                page(.timing) { TimingPane(model: model) }
                page(.speech) { SpeechPane(onSaved: onSpeechSaved) }
                page(.general) { GeneralPane() }
                page(.about) { AboutPane() }
            }
            // 最小值也写明：只写 max 的话，外面的 HStack 每次排版都要把三页（包括看不见的两页）按最小、最大宽度各排一遍来定宽，点键切换会卡。
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
        .frame(minWidth: 1140, maxWidth: .infinity, minHeight: 620, maxHeight: .infinity)
        .background(Theme.window)
        .ignoresSafeArea()
        .tint(Theme.accent)
        .font(Theme.ui(13.5))
    }

    private func page<V: View>(_ tab: SettingsWindowController.Tab, @ViewBuilder _ content: () -> V) -> some View {
        content().opacity(nav.tab == tab ? 1 : 0).allowsHitTesting(nav.tab == tab)
    }
}

// MARK: - 侧栏：设备卡 + 三项导航

struct Sidebar: View {
    @ObservedObject var nav: SettingsNav
    @ObservedObject var model: RemoteModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 44)                // 给红绿灯让位
            HStack(spacing: 10) {
                MiniRemoteIcon()
                VStack(alignment: .leading, spacing: 3) {
                    Text("天猫魔盒 M17S").font(Theme.ui(13, .semibold))
                    HStack(spacing: 5) {
                        Circle().fill(model.connected ? Theme.green : Theme.text3).frame(width: 7, height: 7)
                        Text(model.connected ? "已连接" : "未连接")
                        if model.connected, let b = model.battery {
                            BatteryIcon(level: b).padding(.leading, 3)
                            Text("\(b)%")
                        }
                    }
                    .font(Theme.ui(11)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 14)

            VStack(spacing: 2) {
                ForEach(SettingsWindowController.Tab.allCases, id: \.self) { tab in
                    Button { nav.tab = tab } label: {
                        HStack(spacing: 8) {
                            Image(systemName: tab.symbol).font(Theme.ui(15)).foregroundStyle(Theme.accent).frame(width: 17)
                            Text(tab.title).font(Theme.ui(13.5, nav.tab == tab ? .medium : .regular))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(nav.tab == tab ? Theme.selection : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            Text("OpenRemoteVoice 在菜单栏中运行").font(Theme.ui(11)).foregroundStyle(Theme.text3).padding(.leading, 6).padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Theme.sideTop, Theme.sideBottom], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.sideEdge, lineWidth: 0.5))
    }
}

/// 设备卡里的小遥控器。
struct MiniRemoteIcon: View {
    /// 设计稿两种尺寸：侧栏设备卡 36（圆角 9、机身 10×27）；菜单头 30（圆角 8、机身 9×22）。
    var size: CGFloat = 36
    var corner: CGFloat = 9
    var shell = CGSize(width: 10, height: 27)

    private static func srgb(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    private static let shellFill = LinearGradient(colors: [srgb(0x46464B), srgb(0x1F1F22)], startPoint: .top, endPoint: .bottom)
    private static let key = srgb(0x55555B)
    private static let lit = srgb(0xFFB340)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Theme.fill)
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: shell.width / 2, style: .continuous).fill(Self.shellFill)
                    .overlay(RoundedRectangle(cornerRadius: shell.width / 2, style: .continuous).stroke(Color.black.opacity(0.35), lineWidth: 0.5))
                Circle().fill(Self.key).overlay(Circle().strokeBorder(Self.lit, lineWidth: 1.6)).opacity(0.95)
                    .frame(width: 6, height: 6).padding(.top, 5)
                RoundedRectangle(cornerRadius: 1.5).fill(Self.key).frame(width: 3, height: 7).padding(.top, 15)
            }
            .frame(width: shell.width, height: shell.height)
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
        }
        .frame(width: size, height: size)
    }
}

/// 电池图标，照设计稿的 24×12 画布画，显示成 22×11：外壳描边、里面一条电量、右边一个小凸头。
struct BatteryIcon: View {
    let level: Int
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 24, y: size.height / 12)
            let ink = GraphicsContext.Shading.color(.secondary)
            var shell = ctx
            shell.opacity = 0.45
            shell.stroke(Path(roundedRect: CGRect(x: 0.6, y: 0.6, width: 20.3, height: 10.8), cornerRadius: 3.4), with: ink, lineWidth: 1)
            let full = CGFloat(min(100, max(0, level))) / 100
            ctx.fill(Path(roundedRect: CGRect(x: 2.2, y: 2.2, width: max(2, 17.1 * full), height: 7.6), cornerRadius: 2),
                     with: .color(level <= 20 ? Theme.red : Theme.green))
            var nub = ctx
            nub.opacity = 0.5
            var p = Path(); p.move(to: CGPoint(x: 22.6, y: 4.2)); p.addLine(to: CGPoint(x: 22.6, y: 7.8))
            nub.stroke(p, with: ink, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
        .frame(width: 22, height: 11)
    }
}

// MARK: - 通用部件

/// 页头：大标题 + 一行副标题，右边可以放东西。
struct PageHeader<Accessory: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .center) {
            // 间距和高度是对着设计稿截图量出来的：SwiftUI 的中文行高比网页略矮，按像素补齐。
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(Theme.ui(26, .bold)).tracking(-0.52)
                if !subtitle.isEmpty { Text(subtitle).font(Theme.ui(12.5)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 12)
            accessory
        }
        // 设计稿：页头距顶 22、左 20、右 26；高 40（带副标题 52）。
        .frame(height: subtitle.isEmpty ? 43 : 52)
        .padding(.leading, 20).padding(.trailing, 26).padding(.top, 22)
    }
}

extension PageHeader where Accessory == EmptyView {
    init(title: String, subtitle: String = "") { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

/// 分组标题（组外、左上的小灰字）。
struct GroupTitle: View {
    let text: String
    /// 按键列表：上 12 下 6（第一个上 2）；表单页：上 18 下 7。
    var top: CGFloat = 12
    var bottom: CGFloat = 6
    var body: some View {
        Text(text).font(Theme.ui(12.5, .medium)).foregroundStyle(.secondary)
            .padding(.leading, 6).padding(.top, top).padding(.bottom, bottom)
    }
}

// MARK: - 设计稿的控件：灰色胶囊按钮、胶囊弹出菜单、胶囊分段

/// 胶囊按钮：默认灰底 26 高；small 22 高；primary 蓝底白字。
struct PillButtonStyle: ButtonStyle {
    enum Kind { case regular, small, primary }
    var kind = Kind.regular
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let h: CGFloat = kind == .small ? 22 : 26
        return configuration.label
            .font(Theme.ui(kind == .small ? 12 : 13, kind == .primary ? .medium : .regular))
            .foregroundStyle(kind == .primary ? Color.white : Color.primary)
            .labelStyle(PillLabelStyle())
            .padding(.horizontal, kind == .small ? 10 : 13)
            .frame(minWidth: kind == .primary ? 72 : nil, minHeight: h, maxHeight: h)
            .background(Capsule().fill(kind == .primary ? Theme.accent : Theme.fill))
            .overlay(Capsule().fill(Color.black.opacity(configuration.isPressed ? 0.1 : 0)))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

/// 按钮里的图标：14 号、次要色，和文字隔 6。
struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(Theme.ui(12.5)).foregroundStyle(.secondary)
            configuration.title
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var pillSmall: PillButtonStyle { PillButtonStyle(kind: .small) }
    static var pillPrimary: PillButtonStyle { PillButtonStyle(kind: .primary) }
}

/// 胶囊弹出菜单：系统的弹出菜单（当前项盖在按钮上、打勾），外面套设计稿的灰色胶囊 + 上下箭头。
struct PillPopUp<Value: Hashable>: View {
    struct Item { let value: Value; let title: String; var symbol: String? = nil; var detail: String? = nil; var separatorBefore = false }
    let items: [Item]
    @Binding var selection: Value

    var body: some View {
        PopUpButton(items: items, selection: $selection)
            .fixedSize()
            .padding(.leading, 10).padding(.trailing, 5)
            .frame(height: 24)
            .background(Capsule().fill(Theme.fill))
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.up.chevron.down").font(Theme.ui(9.5, .semibold))
                    .foregroundStyle(.secondary).padding(.trailing, 7).allowsHitTesting(false)
            }
    }

    private struct PopUpButton: NSViewRepresentable {
        let items: [Item]
        @Binding var selection: Value

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeNSView(context: Context) -> NSPopUpButton {
            let b = NSPopUpButton(frame: .zero, pullsDown: false)
            b.isBordered = false
            (b.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            b.font = Theme.nsUI(13)
            b.contentTintColor = .secondaryLabelColor
            b.target = context.coordinator
            b.action = #selector(Coordinator.changed(_:))
            return b
        }

        func updateNSView(_ b: NSPopUpButton, context: Context) {
            context.coordinator.onChange = { i in if items.indices.contains(i) { selection = items[i].value } }
            // 菜单项没变就不重建（重建要重新排字、取图标，每次界面刷新都做会让点键切换变卡），只更新选中项。
            let signature = items.map { "\($0.title)|\($0.symbol ?? "")|\($0.detail ?? "")|\($0.separatorBefore)" }
            defer {
                if let i = items.firstIndex(where: { $0.value == selection }) { b.selectItem(withTag: i) }
                b.frame.size = NSSize(width: b.intrinsicContentSize.width + 16, height: 22)
            }
            guard signature != context.coordinator.signature else { return }
            context.coordinator.signature = signature
            b.removeAllItems()
            for (i, item) in items.enumerated() {
                if item.separatorBefore { b.menu?.addItem(.separator()) }
                let mi = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                let title = NSMutableAttributedString(string: item.title, attributes: [.font: Theme.nsUI(13)])
                if let d = item.detail {
                    title.append(NSAttributedString(string: "  " + d, attributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]))
                }
                mi.attributedTitle = title
                if let sym = item.symbol, let img = NSImage(systemSymbolName: sym, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 12.5, weight: .regular)) {
                    img.isTemplate = true
                    mi.image = img
                }
                mi.tag = i
                b.menu?.addItem(mi)
            }
            // 文字和右边箭头之间留出 14 的位置（defer 里设）
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView b: NSPopUpButton, context: Context) -> CGSize? {
            CGSize(width: b.intrinsicContentSize.width + 16, height: 22)
        }

        final class Coordinator: NSObject {
            var onChange: (Int) -> Void = { _ in }
            var signature: [String] = []
            @objc func changed(_ b: NSPopUpButton) { onChange(b.selectedTag()) }
        }
    }
}

/// 胶囊分段控件：选中段白底、带一点阴影。
struct PillSegmented<Value: Hashable>: View {
    let items: [(Value, String)]
    @Binding var selection: Value
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { value, title in
                Text(title).font(Theme.ui(13, selection == value ? .medium : .regular))
                    .padding(.horizontal, 14).frame(height: 22)
                    .background {
                        if selection == value {
                            Capsule().fill(Theme.knob).shadow(color: .black.opacity(0.16), radius: 1.5, y: 1)
                                .overlay(Capsule().strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
                        }
                    }
                    .contentShape(Capsule())
                    .onTapGesture { selection = value }
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.fill))
    }
}

/// 一组设置行：浅灰底、圆角，行之间用缩进的发丝线隔开（行自己画分隔线）。
struct FormGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.group))
    }
}

/// 组下面的小注释：13 号图标 + 12 号灰字。
struct NoteLine: View {
    let symbol: String
    let text: String
    var color: Color = .secondary
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(Theme.ui(11))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(Theme.ui(12)).foregroundStyle(color)
    }
}

struct Hairline: View {
    var leading: CGFloat = 14
    var trailing: CGFloat = 0
    var body: some View { Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, leading).padding(.trailing, trailing) }
}

/// 表单行：左边标签（定宽），右边控件。
struct FormRow<Trailing: View>: View {
    let label: String
    var optional = false
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Text(label)
                if optional { Text("可选").font(Theme.ui(11.5)).foregroundStyle(Theme.text3) }
            }
            .frame(width: 120, alignment: .leading)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 14).frame(minHeight: 42)
    }
}

/// 两行字的开关行。
struct ToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var disabled = false
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail).font(Theme.ui(12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(PillSwitchStyle()).disabled(disabled)
        }
        .padding(.horizontal, 14).frame(minHeight: 60)
    }
}

/// 设计稿的开关（.sw）：38×22 的轨道，23×18 的白色胶囊钮，开时蓝底、钮靠右。
/// 系统开关在 macOS 15 上是圆钮，窗口不在前台时还会变灰，和设计稿对不上，所以自己画；仍是 Toggle，辅助功能照旧。
struct PillSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Switch(configuration: configuration)
    }

    private struct Switch: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let on = configuration.isOn
            ZStack(alignment: .leading) {
                Capsule().fill(on ? Theme.accent : Theme.fill)
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white)
                    .shadow(color: .black.opacity(0.06), radius: 0.5)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1.5)
                    .frame(width: 23, height: 18)
                    .offset(x: on ? 13 : 2)
            }
            .frame(width: 38, height: 22)
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Capsule())
            .onTapGesture { withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { configuration.isOn.toggle() } }
        }
    }
}

/// 表单里的输入框：浅灰底、圆角，定宽靠右。
struct FieldBox<Content: View>: View {
    var mono = false
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 6) { content }
            .textFieldStyle(.plain)
            .font(mono ? .system(size: 12.5, design: .monospaced) : .system(size: 13))
            .padding(.horizontal, 9).frame(width: 300, height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.fill2))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.separator, lineWidth: 0.5))
    }
}

/// 键帽：⌘、↩ 这类按键符号。
struct Keycap: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.ui(12))
            .padding(.horizontal, 5).frame(minWidth: 22, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Theme.kbd)
                .shadow(color: .black.opacity(0.16), radius: 0, y: 1))
            .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }

    /// "⌘↩" → ["⌘", "↩"]；"⌃F1" → ["⌃", "F1"]。
    static func split(_ display: String) -> [String] {
        var out: [String] = []
        var rest = Substring(display)
        while let c = rest.first, "⌃⌥⇧⌘".contains(c) { out.append(String(c)); rest = rest.dropFirst() }
        if !rest.isEmpty { out.append(String(rest)) }
        return out
    }
}

/// "正在等你按键"的呼吸点。
private struct PulsingDot: View {
    var color = Theme.accent
    @State private var on = false
    var body: some View {
        Circle().fill(color).frame(width: 9, height: 9)
            .overlay(Circle().stroke(color.opacity(0.6), lineWidth: 2).scaleEffect(on ? 2.2 : 1).opacity(on ? 0 : 1))
            .frame(width: 22, height: 22)
            .onAppear { withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { on = true } }
    }
}

// MARK: - 按键页：左边遥控器，右边按实体位置分组的按键列表，选中的键在原位展开编辑

struct KeysPane: View {
    @ObservedObject var model: RemoteModel
    @ObservedObject var nav: SettingsNav

    private static let groups: [(String, [String])] = [
        ("机身顶部", ["power", "m"]),
        ("方向环", ["up", "down", "left", "right", "ok"]),
        ("功能键", ["home", "back", "menu", "voice"]),
        ("音量", ["volUp", "volDown"]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "按键", subtitle: "\(model.base.buttons.count) 个按键 · 点图上或列表里的键，在右边设置它的短按、长按、连按 · 自动保存")
            // 三栏：遥控器图（按实体键会亮，点键是选中）、全部按键的总览（每行写全三种按法）、选中键的设置。
            // 设置栏固定在右边：选键不会把列表挤动。
            HStack(alignment: .top, spacing: 16) {
                RemoteGraphic(model: model).padding(.top, 4).frame(width: 150)
                keyList.frame(width: 268)
                KeyDetail(model: model, nav: nav, id: model.selected, state: model.rowState(model.selected))
                    .id(model.selected)
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(.top, 14).padding(.leading, 14).padding(.trailing, 22).padding(.bottom, 14)
            .frame(maxHeight: .infinity)

            Hairline(leading: 0)
            bottomBar.padding(.leading, 18).padding(.trailing, 22).frame(height: 52)
        }
    }

    private var keyList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let unknown = model.unknownKey {
                        Label("收到一个不属于任何键的信号（\(unknown.id)）。选中对应的键，点「重新识别」再按一次。", systemImage: "exclamationmark.triangle.fill")
                            .font(Theme.ui(12)).foregroundStyle(Theme.amberInk)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6).padding(.bottom, 6)
                    }
                    ForEach(Self.groups, id: \.0) { group in
                        GroupTitle(text: group.0, top: group.0 == Self.groups[0].0 ? 0 : 12)
                        FormGroup {
                            ForEach(Array(group.1.enumerated()), id: \.element) { i, id in
                                if i > 0, model.selected != id, model.selected != group.1[i - 1],
                                   !model.isPressed(id), !model.isPressed(group.1[i - 1]) {
                                    Hairline(leading: 44, trailing: 10)
                                }
                                KeyListRow(model: model, id: id, state: model.rowState(id)).equatable().id(id)
                            }
                        }
                    }
                }
                .padding(.bottom, 4)
            }
            .frame(minWidth: 0, maxWidth: .infinity)          // 同 SettingsRoot：直接定宽，不用先排一遍整个列表
            .onReceive(model.$lastPressed) { id in
                // 按实体键时把对应的行滚进视野
                guard let id, model.isPressed(id) else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
            }
            // 从别处选中的键（比如语音键里的"设置菜单键"）也滚进视野。
            .onChange(of: model.selected) { id in proxy.scrollTo(id) }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if let slot = model.calibrating {
            let isTalk = slot == model.base.talkButtonID
            HStack(spacing: 10) {
                PulsingDot()
                VStack(alignment: .leading, spacing: 1) {
                    Text("请按一下遥控器上的「\(model.base.button(id: slot)?.title ?? slot)」键").font(Theme.ui(13, .semibold))
                    Text((isTalk ? "这个键要按住约 1 秒。" : "按下后自动记录。") + (model.wizardRemaining > 1 ? "后面还有 \(model.wizardRemaining - 1) 个键。" : ""))
                        .font(Theme.ui(11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if model.wizardRemaining > 0 { Button("跳过") { model.skipCalibration() }.buttonStyle(.pill) }
                Button("停止") { model.cancelCalibration() }.buttonStyle(.pill)
            }
        } else {
            HStack(spacing: 10) {
                Button { model.startWizard() } label: { Label("逐个识别全部按键…", systemImage: "av.remote") }.buttonStyle(.pill)
                Spacer()
                Button("恢复默认信号") { model.resetBindings() }.buttonStyle(.pill)
            }
        }
    }
}

/// 左边列表里的一个键：键帽、键名，下面一行写全它的短按、长按、连按。按下时整行琥珀，选中时蓝色块。点它是选中。
struct KeyListRow: View, Equatable {
    // 不订阅 model：按键页（KeysPane）订阅，算出每行的 state 传进来；state 没变的行整行跳过不重算。
    // 不然选一个键、按一下遥控器，13 行都要重算重排，点键切换会卡。行里用到的 model 数据都要放进 RowState。
    let model: RemoteModel
    let id: String
    let state: RemoteModel.RowState
    /// 语音键交给豆包后，语音键那一行的说明跟着变（改的是偏好设置，不在 RowState 里）。
    @AppStorage("voiceKeyUsesIME") private var voiceKeyIME = false

    static func == (a: KeyListRow, b: KeyListRow) -> Bool { a.id == b.id && a.state == b.state }

    private var title: String { model.base.button(id: id)?.title ?? id }
    private var selected: Bool { model.selected == id }
    private var pressed: Bool { model.isPressed(id) }

    var body: some View {
        HStack(spacing: 10) {
            KeyChip(id: id, title: title, pressed: pressed, selected: selected)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title).font(Theme.ui(13.5, selected ? .semibold : .medium)).foregroundStyle(selected ? Theme.accent : Color.primary)
                    if id == "menu" { Text("短按").font(Theme.ui(11)).foregroundStyle(Theme.text3) }
                    if id == "voice" { Text("长按").font(Theme.ui(11)).foregroundStyle(Theme.text3) }
                }
                Text(KeyListRow.summary(model, id)).font(Theme.ui(11.5))
                    .foregroundStyle(model.bindings[id] == nil ? Theme.amberInk : Color.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(pressed ? Theme.liveBG : selected ? Theme.accentSoft : .clear))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(selected && !pressed ? Theme.accentLine : .clear, lineWidth: 1))
        .padding(3)
        .contentShape(Rectangle())
        .onTapGesture {
            if model.calibrating != nil { model.cancelCalibration() }
            // 不加动画：切换时右边整块重排，动画期间每一帧都要排一遍，点键切换会卡。
            model.selected = id
        }
        .animation(.easeOut(duration: 0.07), value: pressed)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            if model.calibrating != nil { model.cancelCalibration() }
            model.selected = id
        }
    }

    /// 一行写全三种按法，比如"⌘W · 连按 2 次 打开 WeChat"。没设的按法不写。
    static func summary(_ model: RemoteModel, _ id: String) -> String {
        guard model.bindings[id] != nil else { return "未识别，选中后点「重新识别」" }
        if id == model.base.talkButtonID { return SpeechSettings.voiceKeyUsesIME ? "按住用豆包语音输入" : "按住说话" }
        var parts = [model.action(for: id).summary]
        if let long = model.longAction(id) { parts.append("长按 " + long.summary) }
        for (n, a) in model.multiAction(id).sorted(by: { $0.key < $1.key }) { parts.append("连按 \(n) 次 " + a.summary) }
        return parts.joined(separator: " · ")
    }
}

/// 键帽小方块：方向键、主页等画符号，其余写字。
struct KeyChip: View {
    let id: String
    let title: String
    var pressed = false
    var selected = false
    var size: CGFloat = 24

    var body: some View {
        let symbol = KeyGlyph.symbol(id)
        let content = symbol.map { AnyView(Image(systemName: $0).font(Theme.ui(size * 0.46, .semibold))) }
            ?? AnyView(Text(title).font(Theme.ui(size * 0.42, .bold)))
        let fg: Color = pressed ? .white : selected ? Theme.accent : id == "power" ? Theme.red : .primary
        return content
            .foregroundStyle(fg)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(pressed ? Theme.amber : selected ? Color.clear : Theme.chip))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).strokeBorder(selected && !pressed ? Theme.accent : .clear, lineWidth: 1.5))
    }
}

/// 右边：选中键的设置。上面是键名和此刻的按键状态，下面是短按 / 长按 / 连按 / 信号。
struct KeyDetail: View {
    let model: RemoteModel
    let nav: SettingsNav
    let id: String
    let state: RemoteModel.RowState

    /// "添加连按"里正在填的次数。换键时整块重建（外面 .id(selected)），自动清空。
    @State private var newCount = ""
    /// 在"按键手感"页调了时间，这里的说明跟着变。
    @AppStorage(PressTiming.longKey) private var longPref = PressTiming.defaultLong
    @AppStorage(PressTiming.gapKey) private var gapPref = PressTiming.defaultGap
    @AppStorage("voiceKeyUsesIME") private var voiceKeyIME = false

    private var button: RemoteButton? { model.base.button(id: id) }
    private var title: String { button?.title ?? id }
    private var pressed: Bool { model.isPressed(id) }
    private var isTalk: Bool { id == model.base.talkButtonID }

    var body: some View {
        // 卡片跟内容一样高，不撑满整列（撑满时下面一大块空白）。
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.bottom, 10)
                editor
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.group))
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            KeyChip(id: id, title: title, pressed: pressed, selected: !pressed, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(Theme.ui(18, .semibold))
                    if id == "menu" { Text("菜单·语音键的短按").font(Theme.ui(12)).foregroundStyle(Theme.text3) }
                    if id == "voice" { Text("菜单·语音键的长按").font(Theme.ui(12)).foregroundStyle(Theme.text3) }
                }
                live
            }
        }
    }

    /// 此刻的状态：正在按 / 刚认出的按法 / 提示可以按一下试试。
    @ViewBuilder private var live: some View {
        Group {
            if pressed {
                Label("正在按", systemImage: "circle.fill").foregroundStyle(Theme.amberInk)
            } else if let r = model.lastRecognized, r.id == id {
                Label("刚才：" + r.text, systemImage: "hand.tap").foregroundStyle(Theme.amberInk)
            } else {
                Label("按一下遥控器上的这个键试试", systemImage: "hand.tap").foregroundStyle(.secondary)
            }
        }
        .font(Theme.ui(12)).labelStyle(.titleAndIcon)
    }

    // MARK: 编辑区

    @ViewBuilder private var editor: some View {
        // 每个键都是同样几行：短按 / 长按 / 连按 / 信号。每种按法的细节（哪个功能键、快捷键、应用、命令）跟在同一行。
        if isTalk {
            editRow("短按") {
                Text("短按就是「菜单」键").foregroundStyle(.secondary)
                Button("设置菜单键") { model.selected = "menu" }.buttonStyle(.pillSmall)
            }
            editRow("长按") {
                if ImeVoice.isInstalled || voiceKeyIME {
                    PillPopUp(items: [.init(value: false, title: "遥控器麦克风，按住说话", symbol: "waveform"),
                                      .init(value: true, title: "豆包语音输入", symbol: ButtonAction.Kind.imeVoice.symbol)],
                              selection: Binding(get: { voiceKeyIME }, set: { voiceKeyIME = $0 }))
                } else {
                    Label("按住说话，松开后识别", systemImage: "waveform").foregroundStyle(.secondary)
                }
                if !voiceKeyIME { Button("语音输入设置…") { nav.tab = .speech }.buttonStyle(.pillSmall) }
            }
        } else {
            let action = model.action(for: id)
            editRow("短按") {
                actionPicker(action, allowPassthrough: true, allowTalk: false, unset: nil) { model.setAction($0 ?? ButtonAction.none, for: id) }
            }
            if model.supports(.long, for: id) {
                editRow("长按") {
                    actionPicker(model.savedLong(id), allowPassthrough: false, allowTalk: true, unset: "同短按") { model.setLong($0, for: id) }
                }
            } else {
                editRow("长按") {
                    Text("按住就是「语音」键").foregroundStyle(.secondary)
                    Button("设置语音键") { model.selected = model.base.talkButtonID }.buttonStyle(.pillSmall)
                }
            }
            multiRows
        }
        editRow("信号") {
            if let key = model.bindings[id] {
                Text("\(key.usage)").font(.system(size: 13, design: .monospaced)).monospacedDigit()
                if !model.isDefaultBinding(id) { Text("已重新识别").font(Theme.ui(11.5)).foregroundStyle(.secondary) }
            } else {
                Text("未识别").foregroundStyle(Theme.amberInk)
            }
            Button(model.calibrating == id ? "等待按键…" : "重新识别") { model.calibrate(id) }
                .buttonStyle(.pillSmall).disabled(model.calibrating == id)
        }
        footnotes
    }

    /// 连按：每个次数一行（次数、动作、删除），最后一行填次数添加。次数 2～9，不用连续。
    @ViewBuilder private var multiRows: some View {
        let multi = model.savedMulti(id)
        let counts = multi.keys.sorted()
        ForEach(Array(counts.enumerated()), id: \.element) { i, n in
            editRow(i == 0 ? "连按" : "", divider: i == 0) {
                Text("\(n) 次").font(Theme.ui(12.5, .medium)).monospacedDigit()
                    .frame(width: 40, height: 22).background(Capsule().fill(Theme.fill))
                actionPicker(multi[n], allowPassthrough: false, allowTalk: false, unset: nil) { model.setMulti($0 ?? ButtonAction.none, count: n, for: id) }
                Spacer(minLength: 6)
                Button { model.setMulti(nil, count: n, for: id) } label: {
                    Image(systemName: "minus.circle.fill").font(Theme.ui(14)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).help("删除连按 \(n) 次")
            }
        }
        addMultiRow(multi, first: counts.isEmpty)
    }

    /// 添加连按：自己填次数，回车或点"添加"。新加的一项先是"不做事"，再在那一行选动作。
    @ViewBuilder private func addMultiRow(_ multi: [Int: ButtonAction], first: Bool) -> some View {
        let text = newCount.trimmingCharacters(in: .whitespaces)
        let n = Int(text)
        let problem: String? = text.isEmpty ? nil
            : n.map { !(2...PressCount.max).contains($0) ? "次数填 2～\(PressCount.max)" : multi[$0] != nil ? "已经有\(PressCount.title($0))" : nil }
              ?? "请填数字"
        let add = {
            guard problem == nil, let n else { return }
            model.setMulti(ButtonAction.none, count: n, for: id)
            newCount = ""
        }
        editRow(first ? "连按" : "", divider: first) {
            TextField("", text: $newCount, prompt: Text("次数"))
                .textFieldStyle(.roundedBorder).controlSize(.small).multilineTextAlignment(.center).frame(width: 56)
                .onSubmit(add)
            Button(action: add) { Label("添加", systemImage: "plus") }
                .buttonStyle(.pillSmall)
                .disabled(n == nil || problem != nil)
            if let problem { Text(problem).font(Theme.ui(11.5)).foregroundStyle(Theme.amberInk) }
            else if first { Text("连着按几下，做对应的事").font(Theme.ui(11.5)).foregroundStyle(.secondary) }
        }
    }

    /// "做什么"菜单的分组：先是不额外做事的几项（同短按 / 交给系统 / 不做事），再是要做的事，按住说话单独放最后。
    private static func actionItems(allowPassthrough: Bool, allowTalk: Bool, unset: String?) -> [PillPopUp<ButtonAction.Kind?>.Item] {
        let plain: [ButtonAction.Kind] = (allowPassthrough ? [.passthrough] : []) + [.none]
        let acts: [ButtonAction.Kind] = [.keystroke, .media, .openApp, .shell]
        var items: [PillPopUp<ButtonAction.Kind?>.Item] = unset.map { [.init(value: nil, title: $0, symbol: "arrow.uturn.left")] } ?? []
        items += plain.map { .init(value: $0, title: $0.title, symbol: $0.symbol) }
        items += acts.enumerated().map { i, k in .init(value: k, title: k.title, symbol: k.symbol, separatorBefore: i == 0) }
        if allowTalk { items.append(.init(value: .talk, title: ButtonAction.Kind.talk.title, symbol: ButtonAction.Kind.talk.symbol, separatorBefore: true)) }
        if ImeVoice.isInstalled {
            items.append(.init(value: .imeVoice, title: ButtonAction.Kind.imeVoice.title, symbol: ButtonAction.Kind.imeVoice.symbol, separatorBefore: !allowTalk))
        }
        return items
    }

    /// 选"做什么"：一个弹出菜单 + 跟在同一行的细节。unset 不为 nil 时第一项是它（选它 = 去掉这一项）。
    @ViewBuilder private func actionPicker(_ saved: ButtonAction?, allowPassthrough: Bool, allowTalk: Bool, unset: String?,
                                           set: @escaping (ButtonAction?) -> Void) -> some View {
        let items = Self.actionItems(allowPassthrough: allowPassthrough, allowTalk: allowTalk, unset: unset)
        PillPopUp(items: items,
                  selection: Binding(get: { saved?.kind }, set: { k in if k != saved?.kind { set(k.map { ButtonAction.empty($0) }) } }))
        switch saved {
        case .media(let key):
            PillPopUp(items: MediaKey.allCases.map { .init(value: $0, title: $0.title, symbol: $0.symbol) },
                      selection: Binding(get: { key }, set: { set(.media($0)) }))
        case .keystroke(_, _, let display):
            ShortcutRecorder(display: display) { code, mods, text in set(.keystroke(keyCode: code, modifiers: mods, display: text)) }
                .buttonStyle(.pillSmall)
        case .openApp(let path):
            if !path.isEmpty {
                Image(nsImage: AppIcon.of(path)).resizable().frame(width: 16, height: 16)
                Text(((path as NSString).lastPathComponent as NSString).deletingPathExtension).lineLimit(1)
            }
            Button(path.isEmpty ? "选择应用…" : "更换…") { chooseApp { set(.openApp(path: $0)) } }.buttonStyle(.pillSmall)
        case .talk:
            Button("识别设置…") { nav.tab = .speech }.buttonStyle(.pillSmall)
        case .imeVoice:
            if !ImeVoice.isInstalled { Text("没有安装豆包输入法").font(Theme.ui(11.5)).foregroundStyle(Theme.amberInk) }
        case .shell(let command):
            TextField("", text: Binding(get: { command }, set: { set(.shell(command: $0)) }), prompt: Text("命令，用 zsh 运行"))
                .textFieldStyle(.roundedBorder).controlSize(.small).frame(minWidth: 120, maxWidth: 220)
        default:
            EmptyView()
        }
    }

    /// 编辑区最下面的说明：一行规则（设了长按或连按才有），真有问题时再加一行提醒。
    @ViewBuilder private var footnotes: some View {
        if !isTalk {
            let sec = { (v: Double) in String(format: "%g", v) }
            let hasLong = model.longAction(id) != nil, hasMulti = !model.multiAction(id).isEmpty
            let action = model.action(for: id)
            if hasLong || hasMulti {
                hint("长按是按住 \(sec(longPref)) 秒，连按是每下间隔 \(sec(gapPref)) 秒内。"
                     + (hasMulti ? "设了连按，短按要多等 \(sec(gapPref)) 秒才执行。" : "设了长按，短按松手才执行。"))
                Button("调整时间…") { nav.tab = .timing }.buttonStyle(.pillSmall).padding(.leading, 44).padding(.top, 5)
                if action == .passthrough, model.systemKeystroke(id) == nil {
                    hint("这个键在 Mac 键盘上没有对应的键：设了长按或连按后，短按的「交给系统」不起作用。", warning: true)
                }
            }
            let all = [action, model.longAction(id)].compactMap { $0 } + Array(model.multiAction(id).values)
            let needsAccess = all.contains { $0.kind == .keystroke || $0.kind == .media } || (action == .passthrough && (hasLong || hasMulti))
            if model.longAction(id) == .talk {
                hint("按住 0.5 秒后开始用 Mac 的麦克风录音，松开后识别，结果和语音键一样直接打进当前应用。")
            }
            if model.longAction(id) == .talk, AVCaptureDevice.authorizationStatus(for: .audio) == .denied {
                hint("没有麦克风权限：系统设置 → 隐私与安全性 → 麦克风，打开 OpenRemoteVoice。", warning: true)
            }
            if model.longAction(id) == .imeVoice {
                hint("按住 \(sec(longPref)) 秒后唤起豆包输入法的语音输入，对着 Mac 说，松开结束，豆包把字打进当前输入框。")
            }
            if action == .imeVoice || model.multiAction(id).values.contains(.imeVoice) {
                hint("按一下唤起豆包输入法的语音输入，对着 Mac 说完再按一下结束。")
            }
            if all.contains(.imeVoice) { imeHints(access: !needsAccess) }
            if needsAccess && !ActionRunner.accessibilityGranted {
                hint("模拟按键需要“辅助功能”权限，在“权限与日志”页打开。", warning: true)
            }
        }
        if isTalk && voiceKeyIME {
            hint(RemoteMic.isAvailable
                 ? "按住语音键时唤起豆包输入法的语音输入，用遥控器的麦克风说，松开结束，豆包把字打进当前输入框。"
                 : "按住语音键时唤起豆包输入法的语音输入，对着 Mac 说，松开结束。装上虚拟麦克风（“语音输入”页）就能用遥控器的麦克风。")
            imeHints(access: true)
        }
        if isTalk { hint("重新识别这个键时，要按住约 1 秒。") }
    }

    /// 用豆包语音输入时的前提：模拟的是豆包默认的语音快捷键（右 Option），要有辅助功能权限、豆包在运行。
    @ViewBuilder private func imeHints(access: Bool) -> some View {
        hint("用的是豆包默认的语音快捷键「右 Option」。在豆包里改过快捷键的话，改回右 Option 才能唤起。")
        if !ImeVoice.isInstalled {
            hint("没有安装豆包输入法。", warning: true)
        } else if !ImeVoice.isRunning {
            hint("豆包输入法没在运行：系统设置 → 键盘 → 输入法，把它加进来。", warning: true)
        }
        if access && !ActionRunner.accessibilityGranted { hint("模拟按键需要“辅助功能”权限，在“权限与日志”页打开。", warning: true) }
    }

    /// 编辑区的一行：左边固定宽度的标签（短按 / 长按 / 连按 / 信号），右边是内容。divider 为 false 时不画上面的分隔线（同一组的后续行）。
    private func editRow<C: View>(_ label: String, divider: Bool = true, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) {
            if divider { Rectangle().fill(Theme.separator).frame(height: 0.5) }
            HStack(spacing: 8) {
                Text(label).font(Theme.ui(12.5, .medium)).foregroundStyle(.secondary).frame(width: 36, alignment: .leading)
                content()
                Spacer(minLength: 0)
            }
            .frame(minHeight: 38)
        }
    }

    private func hint(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(Theme.ui(11.5)).foregroundStyle(warning ? Theme.amberInk : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 44).padding(.top, 4)
    }

    private func chooseApp(_ done: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { done(url.path) }
    }
}

/// 应用图标只向系统取一次：每次界面刷新都去取会让点键切换变卡。
enum AppIcon {
    private static var cache: [String: NSImage] = [:]
    static func of(_ path: String) -> NSImage {
        if let i = cache[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        cache[path] = i
        return i
    }
}

/// 行尾显示的"这个键做什么"：应用带图标，快捷键画成键帽，未录制用虚线框。
extension ButtonAction.Kind {
    var symbol: String {
        switch self {
        case .none: return "nosign"
        case .passthrough: return "arrow.right.to.line"
        case .media: return "speaker.wave.2"
        case .keystroke: return "command"
        case .openApp: return "square.grid.2x2"
        case .shell: return "terminal"
        case .talk: return "mic"
        case .imeVoice: return "character.bubble"
        }
    }
}

extension MediaKey {
    var symbol: String {
        switch self {
        case .volumeUp: return "speaker.wave.2"
        case .volumeDown: return "speaker.wave.1"
        case .mute: return "speaker.slash"
        case .playPause: return "playpause"
        case .next: return "forward"
        case .previous: return "backward"
        }
    }
}

// MARK: - 遥控器图形
// 照实物画（坐标按 180×560 的画布）：细长石墨机身，顶部麦克风孔，电源和 M，方向环四段留缝 + 独立 OK，
// 主页、返回、菜单｜语音合一键，上下两段音量。实体键按下时那一块变琥珀并发一点光；选中的键外面一圈蓝描边。点它是选中。

/// 用画布坐标直接画的形状。
private struct CanvasShape: Shape {
    let path: Path
    func path(in rect: CGRect) -> Path { path }
}

private enum RemoteGeometry {
    static let size = CGSize(width: 180, height: 560)
    static let ring = CGPoint(x: 90, y: 196)
    static let innerR: CGFloat = 29, outerR: CGFloat = 60

    static func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }

    /// 方向环的一段。degrees：右 0、下 90、左 180、上 -90。gap 是两段之间留的缝（度）。
    static func sector(_ degrees: Double, grow: CGFloat = 0, gap: Double = 2.4) -> Path {
        var p = Path()
        let a0 = Angle.degrees(degrees - 45 + gap), a1 = Angle.degrees(degrees + 45 - gap)
        p.addArc(center: ring, radius: outerR + grow, startAngle: a0, endAngle: a1, clockwise: false)
        p.addArc(center: ring, radius: innerR - grow, startAngle: a1, endAngle: a0, clockwise: true)
        p.closeSubpath()
        return p
    }

    /// 音量条的上半或下半。grow > 0 用来画选中的外描边。
    static func volume(up: Bool, grow e: CGFloat = 0) -> Path {
        let x0 = 67 - e, x1 = 113 + e, r = 23 + e, c: CGFloat = 6 + e
        var p = Path()
        if up {
            let bottom = 429 + e
            p.move(to: CGPoint(x: x0, y: bottom - c))
            p.addLine(to: CGPoint(x: x0, y: 369))
            p.addArc(center: CGPoint(x: 90, y: 369), radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            p.addLine(to: CGPoint(x: x1, y: bottom - c))
            p.addQuadCurve(to: CGPoint(x: x1 - c, y: bottom), control: CGPoint(x: x1, y: bottom))
            p.addLine(to: CGPoint(x: x0 + c, y: bottom))
            p.addQuadCurve(to: CGPoint(x: x0, y: bottom - c), control: CGPoint(x: x0, y: bottom))
        } else {
            let top = 435 - e
            p.move(to: CGPoint(x: x0, y: top + c))
            p.addQuadCurve(to: CGPoint(x: x0 + c, y: top), control: CGPoint(x: x0, y: top))
            p.addLine(to: CGPoint(x: x1 - c, y: top))
            p.addQuadCurve(to: CGPoint(x: x1, y: top + c), control: CGPoint(x: x1, y: top))
            p.addLine(to: CGPoint(x: x1, y: 495))
            p.addArc(center: CGPoint(x: 90, y: 495), radius: r, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        }
        p.closeSubpath()
        return p
    }
}

struct RemoteGraphic: View {
    @ObservedObject var model: RemoteModel
    @Environment(\.colorScheme) private var scheme
    /// 画布 180 宽，显示成这么宽。
    var width: CGFloat = 140

    private var dark: Bool { scheme == .dark }
    private var keyFill: Color { dark ? Color(red: 0.282, green: 0.282, blue: 0.306) : Color(red: 0.243, green: 0.243, blue: 0.263) }
    private let glyphColor = Color(red: 0.84, green: 0.84, blue: 0.86)
    private let lit = Color(red: 1.0, green: 0.70, blue: 0.25)
    private let litGlow = Color(red: 1.0, green: 0.62, blue: 0.04)
    private let litInk = Color(red: 0.29, green: 0.165, blue: 0.0)

    private func title(_ id: String) -> String { model.base.button(id: id)?.title ?? id }

    private func select(_ id: String) {
        if model.calibrating != nil { model.cancelCalibration() }
        // 不加动画：展开动画期间整列每一帧都要重新排版，点键切换会卡（实测一次切换主线程忙的时间翻倍还多）。
        model.selected = id
    }

    var body: some View {
        let s = width / RemoteGeometry.size.width
        ZStack(alignment: .topLeading) {
            bodyShell
            // 麦克风孔
            CanvasShape(path: RemoteGeometry.circle(CGPoint(x: 90, y: 38), 3.4)).fill(Color(white: 0.035))
            CanvasShape(path: RemoteGeometry.circle(CGPoint(x: 90, y: 38), 4.6)).stroke(Color.white.opacity(0.08), lineWidth: 1)

            key("power", RemoteGeometry.circle(CGPoint(x: 56, y: 86), 15.5), outline: RemoteGeometry.circle(CGPoint(x: 56, y: 86), 18.9), at: CGPoint(x: 56, y: 86)) {
                Image(systemName: "power").font(Theme.ui(14, .semibold)).foregroundStyle(Color(red: 1, green: 0.27, blue: 0.23))
            }
            key("m", RemoteGeometry.circle(CGPoint(x: 124, y: 86), 15.5), outline: RemoteGeometry.circle(CGPoint(x: 124, y: 86), 18.9), at: CGPoint(x: 124, y: 86)) {
                Text("M").font(Theme.ui(15, .semibold))
            }

            ForEach([("right", 0.0), ("down", 90.0), ("left", 180.0), ("up", -90.0)], id: \.0) { id, deg in
                let a = deg * .pi / 180
                key(id, RemoteGeometry.sector(deg), outline: RemoteGeometry.sector(deg, grow: 3, gap: 1.2),
                    at: CGPoint(x: 90 + 44.5 * cos(a), y: 196 + 44.5 * sin(a))) {
                    Image(systemName: KeyGlyph.symbol(id) ?? "circle").font(Theme.ui(11, .bold))
                }
            }
            key("ok", RemoteGeometry.circle(RemoteGeometry.ring, 24), outline: RemoteGeometry.circle(RemoteGeometry.ring, 27.4),
                fill: dark ? Color(red: 0.2, green: 0.2, blue: 0.216) : Color(red: 0.169, green: 0.169, blue: 0.18),
                at: RemoteGeometry.ring) {
                Text("OK").font(Theme.ui(13.5, .semibold))
            }

            key("home", RemoteGeometry.circle(CGPoint(x: 50, y: 300), 16), outline: RemoteGeometry.circle(CGPoint(x: 50, y: 300), 19.4), at: CGPoint(x: 50, y: 300)) {
                Image(systemName: "house").font(Theme.ui(12, .medium))
            }
            key("back", RemoteGeometry.circle(CGPoint(x: 90, y: 300), 16), outline: RemoteGeometry.circle(CGPoint(x: 90, y: 300), 19.4), at: CGPoint(x: 90, y: 300)) {
                Image(systemName: "arrow.uturn.backward").font(Theme.ui(12, .medium))
            }
            comboKey

            key("volUp", RemoteGeometry.volume(up: true), outline: RemoteGeometry.volume(up: true, grow: 3.4), at: CGPoint(x: 90, y: 392)) {
                Image(systemName: "plus").font(Theme.ui(15, .semibold))
            }
            key("volDown", RemoteGeometry.volume(up: false), outline: RemoteGeometry.volume(up: false, grow: 3.4), at: CGPoint(x: 90, y: 477)) {
                Image(systemName: "minus").font(Theme.ui(15, .semibold))
            }
        }
        .frame(width: RemoteGeometry.size.width, height: RemoteGeometry.size.height, alignment: .topLeading)
        .scaleEffect(s, anchor: .topLeading)
        .frame(width: width, height: RemoteGeometry.size.height * s, alignment: .topLeading)
        .shadow(color: .black.opacity(dark ? 0.55 : 0.2), radius: 12, y: 12)
    }

    private var bodyShell: some View {
        let shell = Path(roundedRect: CGRect(x: 20, y: 10, width: 140, height: 530), cornerRadius: 62, style: .continuous)
        return ZStack(alignment: .topLeading) {
            CanvasShape(path: shell).fill(LinearGradient(
                colors: dark ? [Color(red: 0.267, green: 0.267, blue: 0.286), Color(red: 0.173, green: 0.173, blue: 0.188)]
                             : [Color(red: 0.196, green: 0.196, blue: 0.212), Color(red: 0.106, green: 0.106, blue: 0.114)],
                startPoint: .top, endPoint: .bottom))
            CanvasShape(path: shell).fill(LinearGradient(stops: [.init(color: .white.opacity(0.11), location: 0), .init(color: .white.opacity(0), location: 0.22)],
                                                          startPoint: .top, endPoint: .bottom))
            CanvasShape(path: shell).stroke(Color.white.opacity(dark ? 0.22 : 0.12), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }

    /// 一个键：底色、按下的琥珀光、选中的蓝描边、符号。
    private func key<G: View>(_ id: String, _ path: Path, outline: Path, fill: Color? = nil,
                              at point: CGPoint, @ViewBuilder glyph: () -> G) -> some View {
        let down = model.isPressed(id)
        let shape = CanvasShape(path: path)
        return ZStack(alignment: .topLeading) {
            if down { shape.fill(litGlow).blur(radius: 6).opacity(0.5) }
            shape.fill(down ? lit : (fill ?? keyFill))
            if model.selected == id { CanvasShape(path: outline).stroke(Theme.accent, lineWidth: 2.4) }
            glyph().foregroundStyle(down ? litInk : glyphColor).position(point)
                .frame(width: RemoteGeometry.size.width, height: RemoteGeometry.size.height)
        }
        .frame(width: RemoteGeometry.size.width, height: RemoteGeometry.size.height)
        .contentShape(shape)
        .onTapGesture { select(id) }
        .opacity(model.bindings[id] == nil ? 0.45 : 1)
        .animation(.easeOut(duration: 0.07), value: down)
        .help(title(id))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title(id))
        .accessibilityAddTraits(model.selected == id ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select(id) }
    }

    /// 菜单｜语音合一键：同一个键帽上画三横线和麦克风。点上半是菜单，点下半是语音。
    private var comboKey: some View {
        let c = CGPoint(x: 130, y: 300)
        let down = model.isPressed("menu") || model.isPressed("voice")
        let sel = model.selected == "menu" || model.selected == "voice"
        let cap = CanvasShape(path: RemoteGeometry.circle(c, 17.5))
        let topHalf = CanvasShape(path: Path(CGRect(x: c.x - 17.5, y: c.y - 17.5, width: 35, height: 17.5)))
        let bottomHalf = CanvasShape(path: Path(CGRect(x: c.x - 17.5, y: c.y, width: 35, height: 17.5)))
        return ZStack(alignment: .topLeading) {
            if down { cap.fill(litGlow).blur(radius: 6).opacity(0.5) }
            cap.fill(down ? lit : keyFill)
            if sel { CanvasShape(path: RemoteGeometry.circle(c, 20.9)).stroke(Theme.accent, lineWidth: 2.4) }
            Image(systemName: "line.3.horizontal").font(Theme.ui(9, .semibold)).foregroundStyle(down ? litInk : glyphColor)
                .position(x: c.x, y: c.y - 6.5)
            Image(systemName: "mic").font(Theme.ui(9, .semibold)).foregroundStyle(down ? litInk : lit)
                .position(x: c.x, y: c.y + 6.5)
            topHalf.fill(Color.white.opacity(0.001)).onTapGesture { select("menu") }.help(title("menu"))
                .accessibilityElement(children: .ignore).accessibilityLabel(title("menu"))
                .accessibilityAddTraits(.isButton).accessibilityAction { select("menu") }
            bottomHalf.fill(Color.white.opacity(0.001)).onTapGesture { select("voice") }.help(title("voice"))
                .accessibilityElement(children: .ignore).accessibilityLabel(title("voice"))
                .accessibilityAddTraits(.isButton).accessibilityAction { select("voice") }
        }
        .frame(width: RemoteGeometry.size.width, height: RemoteGeometry.size.height)
        .animation(.easeOut(duration: 0.07), value: down)
    }
}

/// 点一下，再按键盘上的组合键，就录下来。
struct ShortcutRecorder: View {
    let display: String
    let onRecord: (UInt16, UInt, String) -> Void
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "请在键盘上按下快捷键…" : (display.isEmpty ? "未录制 · 点击录制" : display)) {
            if recording { stop() } else { start() }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            onRecord(e.keyCode, mods.rawValue, Shortcut.display(keyCode: e.keyCode, modifiers: mods, characters: e.charactersIgnoringModifiers))
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

// MARK: - 语音输入页

struct SpeechPane: View {
    let onSaved: () -> Void
    @State private var enabled = false
    @State private var typeText = true
    @State private var kind = SpeechProtocol.azure
    @State private var keys: [SpeechProtocol: String] = [:]
    @State private var showKey = false
    @State private var region = ""
    @State private var azureEndpoint = ""
    @State private var baseURL = ""
    @State private var model = ""
    @State private var language = "zh-CN"
    @State private var status = ""
    @State private var statusOK = false
    @State private var statusIsError = false
    @State private var testing = false
    @State private var loaded = false
    /// 按住语音键时谁来识别：false = 上面配置的识别服务（Azure / OpenAI 兼容），true = 豆包输入法。
    @AppStorage("voiceKeyUsesIME") private var useIME = false
    @State private var vmicInstalled = VirtualMic.isInstalled
    @State private var vmicStage = ""
    @State private var vmicProblem = ""
    @State private var vmicBusy = false

    private static let languages: [(String, String)] = [
        ("zh-CN", "简体中文"), ("zh-HK", "粤语"), ("zh-TW", "繁体中文"), ("en-US", "英语"), ("ja-JP", "日语"), ("ko-KR", "韩语"),
    ]

    private var form: SpeechServiceConfig {
        SpeechServiceConfig(kind: kind, key: (keys[kind] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                            language: language.trimmingCharacters(in: .whitespaces),
                            region: region.trimmingCharacters(in: .whitespaces), azureEndpoint: azureEndpoint.trimmingCharacters(in: .whitespaces),
                            baseURL: baseURL.trimmingCharacters(in: .whitespaces), model: model.trimmingCharacters(in: .whitespaces))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "语音输入") { comboHint }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    FormGroup {
                        FormRow(label: "谁来识别") {
                            PillSegmented(items: [(false, "识别服务"), (true, "豆包输入法")], selection: $useIME)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        NoteLine(symbol: "info.circle", text: useIME
                                 ? "按住语音键时替你按豆包的语音快捷键（右 Option），豆包把字打进当前输入框。不用填密钥。"
                                 : "松开语音键后，把录到的声音发给你在下面配置的服务（Azure 或 OpenAI 兼容接口）转成文字。")
                    }
                    .padding(.horizontal, 8).padding(.top, 8)

                    if useIME { imeSection } else {
                    GroupTitle(text: "识别结果", top: 18, bottom: 7)
                    FormGroup {
                        ToggleRow(title: "松开语音键后，把说的话转成文字", detail: "按住遥控器上的语音键说话，松开即开始识别。", isOn: $enabled)
                        Hairline()
                        ToggleRow(title: "文字直接输入到当前输入框",
                                  detail: enabled && typeText && !ActionRunner.accessibilityGranted
                                      ? "还没有“辅助功能”权限，打不了字，文字只能放到剪贴板。在“权限与日志”页打开。"
                                      : "像键盘打字一样输入到当前应用，光标在哪就打到哪。",
                                  isOn: $typeText, disabled: !enabled)
                    }

                    GroupTitle(text: "识别服务", top: 18, bottom: 7)
                    FormGroup {
                        FormRow(label: "接口协议") {
                            PillSegmented(items: [(SpeechProtocol.azure, "Azure Speech"), (.openAI, "OpenAI 兼容")], selection: $kind)
                        }
                        Hairline()
                        if kind == .azure {
                            FormRow(label: "密钥") { keyField(prompt: "未设置") }
                            Hairline()
                            FormRow(label: "区域") { FieldBox(mono: true) { TextField("", text: $region, prompt: Text("例如 eastasia")) } }
                            Hairline()
                            FormRow(label: "自定义地址", optional: true) {
                                FieldBox { TextField("", text: $azureEndpoint, prompt: Text("留空则使用所选区域的默认地址")) }
                            }
                        } else {
                            FormRow(label: "常见服务") {
                                Menu {
                                    ForEach(SpeechSettings.presets) { p in Button(p.name) { baseURL = p.baseURL; model = p.model } }
                                } label: { Text("填入地址和模型").font(Theme.ui(13)) }
                                .menuStyle(.borderlessButton).fixedSize()
                                .padding(.leading, 10).padding(.trailing, 6).frame(height: 24)
                                .background(Capsule().fill(Theme.fill))
                            }
                            Hairline()
                            FormRow(label: "接口地址") { FieldBox { TextField("", text: $baseURL, prompt: Text("例如 https://api.openai.com/v1")) } }
                            Hairline()
                            FormRow(label: "密钥") { keyField(prompt: "本机服务可以不填") }
                            Hairline()
                            FormRow(label: "模型") { FieldBox(mono: true) { TextField("", text: $model, prompt: Text("例如 whisper-1")) } }
                        }
                        Hairline()
                        FormRow(label: "语言") {
                            PillPopUp(items: languageOptions.map { code, name in .init(value: code, title: name.isEmpty ? code : name, detail: name.isEmpty ? nil : code) },
                                      selection: $language)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        if form.isPlaintext {
                            NoteLine(symbol: "exclamationmark.triangle.fill", text: "这个地址不是 https，密钥和语音会明文传输。只在你信任的网络里用。", color: Theme.amberInk)
                        }
                    }
                    .padding(.horizontal, 8).padding(.top, 8)
                    }
                }
                .padding(.top, 14).padding(.leading, 20).padding(.trailing, 26).padding(.bottom, 16)
            }

            if !useIME {
            HStack(spacing: 10) {
                Button("测试连接") { test() }.buttonStyle(.pill).disabled(testing)
                if testing { ProgressView().controlSize(.small) }
                HStack(spacing: 5) {
                    if statusOK { Image(systemName: "checkmark").font(Theme.ui(11.5, .bold)).foregroundStyle(Theme.green) }
                    Text(status).lineLimit(2)
                }
                .font(Theme.ui(12.5)).foregroundStyle(statusIsError ? Theme.amberInk : Color.secondary)
                Spacer()
                Button("保存") { save() }.buttonStyle(.pillPrimary).keyboardShortcut(.defaultAction)
            }
            .padding(.leading, 20).padding(.trailing, 26).padding(.bottom, 24)   // 对齐设计稿：按钮底边距窗口底 21
            }
        }
        .onAppear { if !loaded { load(); loaded = true }; vmicInstalled = VirtualMic.isInstalled }
        .onReceive(NotificationCenter.default.publisher(for: SpeechSettings.changed)) { _ in enabled = SpeechSettings.enabled }
    }

    // MARK: 豆包输入法

    private var imeSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupTitle(text: "豆包输入法", top: 18, bottom: 7)
            FormGroup {
                FormRow(label: "豆包输入法") {
                    if !ImeVoice.isInstalled { status("没有安装", ok: false) }
                    else if !ImeVoice.isRunning { status("没在运行：系统设置 → 键盘 → 输入法，把它加进来", ok: false) }
                    else { status("已就绪", ok: true) }
                }
                Hairline()
                FormRow(label: "虚拟麦克风") {
                    if vmicInstalled { status("BlackHole 已安装", ok: true) }
                    else {
                        HStack(spacing: 8) {
                            if vmicBusy { ProgressView().controlSize(.small); Text(vmicStage).foregroundStyle(.secondary) }
                            else if !vmicProblem.isEmpty { Text(vmicProblem).foregroundStyle(Theme.amberInk).lineLimit(2) }
                            Button("安装") { installVirtualMic() }.buttonStyle(.pillPrimary).disabled(vmicBusy)
                        }
                        .font(Theme.ui(12.5))
                    }
                }
                Hairline()
                FormRow(label: "辅助功能权限") {
                    if ActionRunner.accessibilityGranted { status("已打开", ok: true) }
                    else { status("没打开，在“权限与日志”页打开", ok: false) }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                NoteLine(symbol: "mic", text: vmicInstalled
                         ? "按住语音键时，系统的麦克风临时切到虚拟麦克风，豆包听到的是遥控器的声音；松开后切回原来的麦克风。Mac 合着盖也能用。"
                         : "没装虚拟麦克风时，豆包用 Mac 自己的麦克风，要对着电脑说，合盖时用不了。装上后就用遥控器的麦克风。")
                if !vmicInstalled {
                    NoteLine(symbol: "arrow.down.circle", text: "安装会从 BlackHole 官网下载 \(VirtualMic.version) 版安装包（约 100 KB），核对校验值和开发者签名后安装，要输一次管理员密码，系统音频会断一下。BlackHole 是免费开源的虚拟声卡，不随 OpenRemoteVoice 分发。")
                }
                NoteLine(symbol: "keyboard", text: "豆包的语音快捷键要保持默认的右 Option。")
            }
            .padding(.horizontal, 8).padding(.top, 8)
        }
    }

    private func status(_ text: String, ok: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Theme.green : Theme.amberInk)
            Text(text).foregroundStyle(ok ? Color.secondary : Theme.amberInk)
        }
        .font(Theme.ui(12.5))
    }

    private func installVirtualMic() {
        vmicBusy = true; vmicProblem = ""
        VirtualMic.install(stage: { vmicStage = $0 }) { problem in
            vmicBusy = false
            vmicInstalled = VirtualMic.isInstalled
            vmicProblem = problem ?? ""
        }
    }

    private var languageOptions: [(String, String)] {
        Self.languages.contains(where: { $0.0 == language }) ? Self.languages : Self.languages + [(language, "")]
    }

    /// 页头右边的小提示：菜单和语音是同一枚键。
    private var comboHint: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(white: 0.28), Color(white: 0.15)], startPoint: .top, endPoint: .bottom))
                VStack(spacing: 2) {
                    Image(systemName: "line.3.horizontal").font(Theme.ui(8, .semibold)).foregroundStyle(Color(white: 0.84))
                    Image(systemName: "mic").font(Theme.ui(8, .semibold)).foregroundStyle(Color(red: 1, green: 0.70, blue: 0.25))
                }
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                (Text("菜单｜语音").font(Theme.ui(12, .semibold)).foregroundColor(.primary) + Text(" 同一枚键"))
                Text("短按＝菜单　长按＝按住说话")
            }
            .font(Theme.ui(12)).foregroundStyle(.secondary)
        }
        .padding(.leading, 6).padding(.trailing, 12).frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill2))
    }

    private func keyField(prompt: String) -> some View {
        FieldBox {
            if showKey { TextField("", text: keyBinding, prompt: Text(prompt)) }
            else { SecureField("", text: keyBinding, prompt: Text(prompt)) }
            Button { showKey.toggle() } label: {
                Image(systemName: showKey ? "eye.slash" : "eye").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).help(showKey ? "隐藏密钥" : "显示密钥")
        }
    }

    private var keyBinding: Binding<String> {
        Binding(get: { keys[kind] ?? "" }, set: { keys[kind] = $0 })
    }

    private func setStatus(_ text: String, ok: Bool = false, error: Bool = false) {
        status = text; statusOK = ok; statusIsError = error
    }

    private func load() {
        let c = SpeechSettings.config
        enabled = SpeechSettings.enabled
        typeText = SpeechSettings.typeText
        kind = c.kind; region = c.region; azureEndpoint = c.azureEndpoint; baseURL = c.baseURL; model = c.model; language = c.language
        for k in SpeechProtocol.allCases { keys[k] = SpeechSettings.key(for: k) }
        setStatus("")
    }

    private func save() {
        let c = form
        SpeechSettings.config = c
        SpeechSettings.enabled = enabled
        SpeechSettings.typeText = typeText
        if enabled && !c.isComplete { setStatus("已保存，但配置还不完整，识别不会工作。", error: true) }
        else { setStatus(enabled ? "已保存。按住语音键说话，松开后会显示识别出的文字。" : "已保存。语音识别是关闭的。") }
        onSaved()
    }

    /// 发一秒静音过去，只验证地址、密钥、模型、网络通不通。
    private func test() {
        let c = form
        guard c.isComplete else { setStatus("请先把上面的配置填完整。", error: true); return }
        testing = true; setStatus("正在连接…")
        var silent = RemoteVoiceRecording()
        for i in 0..<100 { silent.append(payload: [UInt8](repeating: 0, count: 20), time: Double(i) * 0.01) }
        let start = Date()
        SpeechRecognizer.recognize(wav: silent.wavData(), config: c) { result in
            testing = false
            switch result {
            case .success: setStatus("连接正常 · \(Int(Date().timeIntervalSince(start) * 1000)) 毫秒", ok: true)
            case .failure(let e): setStatus("连接失败：\(e)", error: true)
            }
        }
    }
}

// MARK: - 权限与日志页

struct GeneralPane: View {
    @State private var inputMonitoring = RemoteMonitor.access() == .granted
    @State private var accessibility = ActionRunner.accessibilityGranted
    @State private var recent: [LogLine] = []
    @StateObject private var launch = LaunchAtLogin()
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "权限与日志")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    FormGroup {
                        permissionRow("输入监控", detail: "读取遥控器发来的按键信号。", symbol: "keyboard",
                                      tile: Color(nsColor: .systemGray), granted: inputMonitoring) {
                            open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
                        }
                        Hairline()
                        permissionRow("辅助功能", detail: "执行映射的按键，并把识别出的文字输入到当前输入框。", symbol: "accessibility",
                                      tile: Theme.accent, granted: accessibility) {
                            ActionRunner.requestAccessibility()
                            _ = CGRequestPostEventAccess()
                            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                        }
                    }
                    HStack(spacing: 4) {
                        Text("两项权限在「系统设置 › 隐私与安全性」中管理 ·").foregroundStyle(.secondary)
                        Button { open("x-apple.systempreferences:com.apple.preference.security?Privacy") } label: {
                            Text("打开系统设置…").foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .font(Theme.ui(12)).padding(.horizontal, 8).padding(.top, 8)

                    GroupTitle(text: "系统蓝牙", top: 18, bottom: 7)
                    FormGroup {
                        BluetoothTweakRow(tweak: .voice, symbol: "waveform", tile: Color(nsColor: .systemOrange),
                                          detail: "macOS 默认只让遥控器送过来约三分之一的语音，识别常常听不清。打开后语音完整送到。")
                        Hairline(leading: 54)
                        BluetoothTweakRow(title: "自动重连遥控器", symbol: "arrow.triangle.2.circlepath", tile: Color(nsColor: .systemGreen),
                                          detail: "蓝牙键盘鼠标重连后，系统会把遥控器又压回只送三分之一。打开后发现声音不全就自动重启系统蓝牙，几秒后恢复。",
                                          read: { BluetoothAutoRecover.isInstalled }, write: { BluetoothAutoRecover.set($0, completion: $1) })
                        Hairline(leading: 54)
                        BluetoothTweakRow(tweak: .pairing, symbol: "dot.radiowaves.left.and.right", tile: Color(nsColor: .systemBlue),
                                          detail: "遥控器的老固件不认 macOS 默认的配对请求，打开后才配得上。")
                    }
                    Text("自动重连遥控器要配合语音完整传输使用：打开时输一次管理员密码，只允许 OpenRemoteVoice 免密码运行“重启系统蓝牙”这一条命令；按住语音键时收到的声音不到七成就自动重启，45 秒内最多一次。另外两个是系统蓝牙服务的设置，对整台 Mac 生效，切换要输管理员密码，会重启系统蓝牙，键盘鼠标断开几秒。语音完整传输改的是：接受蓝牙设备自己请求的连接参数（macOS 默认会压低）。配对兼容模式只在第一次配对或重新配对遥控器时需要；开着期间，新配对的双模设备（比如耳机）不会共享两种蓝牙的密钥。")
                        .font(Theme.ui(12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8).padding(.top, 8)

                    GroupTitle(text: "启动", top: 18, bottom: 7)
                    FormGroup {
                        ToggleRow(title: "登录时自动打开", detail: "开机登录后自动在菜单栏里运行，不用每次手动打开。",
                                  isOn: Binding(get: { launch.isOn }, set: { launch.set($0) }))
                    }
                    launchNote

                    GroupTitle(text: "日志", top: 18, bottom: 7)
                    FormGroup {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("日志文件")
                                Text((Log.url.path as NSString).abbreviatingWithTildeInPath).font(Theme.mono).foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            Button("打开日志") { NSWorkspace.shared.open(Log.url) }.buttonStyle(.pill)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 60)
                        VStack(alignment: .leading, spacing: 0) {
                            if recent.isEmpty {
                                Text("还没有记录").foregroundStyle(Theme.text3).frame(height: 20)
                            } else {
                                // 时间（浅）  类别（深）  内容（灰）；行高 1.75
                                ForEach(Array(recent.enumerated()), id: \.offset) { _, line in
                                    (Text(line.time).foregroundColor(Theme.text3)
                                     + Text("  " + line.kind).font(.system(size: 11.5, weight: .medium, design: .monospaced)).foregroundColor(.primary)
                                     + Text("  " + line.text).foregroundColor(.secondary))
                                        .lineLimit(1).frame(height: 20)
                                }
                            }
                        }
                        .font(Theme.mono)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.fill2))
                        .padding(.horizontal, 14).padding(.bottom, 12)
                    }
                }
                .padding(.top, 14).padding(.leading, 20).padding(.trailing, 26).padding(.bottom, 20)
            }
        }
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
    }

    /// 登录项需要用户批准、出错或不可用时，在开关下面说一句怎么办。
    @ViewBuilder private var launchNote: some View {
        Group {
            if let error = launch.error {
                NoteLine(symbol: "exclamationmark.triangle", text: "没能修改登录项：\(error)", color: Theme.red)
            } else if launch.state == .needsApproval {
                HStack(spacing: 4) {
                    NoteLine(symbol: "exclamationmark.circle", text: "还要在「系统设置 › 通用 › 登录项」里允许 OpenRemoteVoice ·", color: Theme.amberInk)
                    Button { launch.openSystemSettings() } label: { Text("打开登录项…").font(Theme.ui(12)).foregroundStyle(Theme.accent) }
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 8).padding(.top, 8)
    }

    private func refresh() {
        launch.refresh()
        inputMonitoring = RemoteMonitor.access() == .granted
        accessibility = ActionRunner.accessibilityGranted
        recent = Self.tail(5)
    }

    struct LogLine { let time: String; let kind: String; let text: String }

    /// 日志最后几行，拆成（时:分:秒，类别，内容）。日志本身不含语音和识别出的文字；调试用的行不显示。
    private static func tail(_ n: Int) -> [LogLine] {
        guard let h = try? FileHandle(forReadingFrom: Log.url) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let cut = size > 16384
        try? h.seek(toOffset: cut ? size - 16384 : 0)
        guard let data = try? h.readToEnd() else { return [] }
        // 从中间读起时开头可能切在一个汉字的半截：严格解码会整段失败，所以容错解码，并丢掉被切断的第一行
        var lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        if cut, !lines.isEmpty { lines.removeFirst() }
        let noise = ["窗口号", "调试", "系统音量图标接口", "原始按键报告", "松开 ", "浮窗："]
        return lines.compactMap { line -> LogLine? in
            // "[12-06 09:08:48.248] 遥控器已连接"
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { return nil }
            let stamp = line[line.index(after: line.startIndex)..<close]
            let time = stamp.split(separator: " ").last.map { String($0.prefix(8)) } ?? String(stamp)
            var msg = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
            if noise.contains(where: msg.contains) { return nil }
            if msg.hasPrefix("启动 ") { msg = "启动" }
            return LogLine(time: time, kind: category(msg), text: msg)
        }
        .suffix(n).map { $0 }
    }

    private static func category(_ m: String) -> String {
        if m.contains("识别") || m.contains("说话") { return "语音" }
        if m.contains("已输入") || m.contains("剪贴板") { return "输入" }
        if m.contains("按法") || m.contains("按下") || m.contains("校准") || m.contains("动作") || m.contains("漏键") { return "按键" }
        if m.contains("连接") || m.contains("断开") || m.contains("电量") || m.contains("拦截") || m.contains("监听") { return "连接" }
        return "应用"
    }

    private func open(_ url: String) { NSWorkspace.shared.open(URL(string: url)!) }

    private func permissionRow(_ title: String, detail: String, symbol: String, tile: Color, granted: Bool,
                               open: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(Theme.ui(15, .medium)).foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tile))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail).font(Theme.ui(12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if granted {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").font(Theme.ui(16)).foregroundStyle(.white, Theme.green)
                    Text("已授权").font(Theme.ui(13)).foregroundStyle(.secondary)
                }
            } else {
                Button("去打开…", action: open).buttonStyle(.pill)
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 60)
    }
}

/// 一个系统蓝牙设置的开关行（BluetoothTweak）。开关要管理员密码（系统弹窗），会重启系统蓝牙；每 2 秒重读一次实际状态。
struct BluetoothTweakRow: View {
    let title: String
    let symbol: String
    let tile: Color
    let detail: String
    /// 现在是不是开着（从系统文件读）。
    let read: () -> Bool
    /// 打开或关闭（会弹管理员密码框），结束后回调原因，nil 表示成功。
    let write: (Bool, @escaping (String?) -> Void) -> Void

    init(tweak: BluetoothTweak, symbol: String, tile: Color, detail: String) {
        self.init(title: tweak.title, symbol: symbol, tile: tile, detail: detail, read: { tweak.isOn }, write: { tweak.set($0, completion: $1) })
    }
    init(title: String, symbol: String, tile: Color, detail: String, read: @escaping () -> Bool,
         write: @escaping (Bool, @escaping (String?) -> Void) -> Void) {
        self.title = title; self.symbol = symbol; self.tile = tile; self.detail = detail; self.read = read; self.write = write
    }
    @State private var on = false
    @State private var busy = false
    @State private var problem: String?
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(Theme.ui(14, .medium)).foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tile))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Group {
                    if busy { Text("等待输入管理员密码…") }
                    else if let problem { Text(problem).foregroundStyle(Theme.amberInk) }
                    else { Text(detail) }
                }
                .font(Theme.ui(12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if busy { ProgressView().controlSize(.small) }
            Toggle("", isOn: Binding(get: { on }, set: { want in
                busy = true; problem = nil
                write(want) { p in
                    busy = false
                    problem = p == "已取消" ? nil : p
                    on = read()
                }
            }))
            .toggleStyle(.switch).labelsHidden().disabled(busy)
        }
        .padding(.horizontal, 14).frame(minHeight: 60)
        .onAppear { on = read() }
        .onReceive(tick) { _ in if !busy { on = read() } }
    }
}
