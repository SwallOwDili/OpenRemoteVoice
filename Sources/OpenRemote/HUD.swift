import AppKit
import SwiftUI

/// 语音浮窗：从屏幕顶部正中（有刘海的屏幕就是刘海）往下长出来的黑色岛。
/// 录音时显示跟着声音跳的波形，识别时显示加载动画，之后显示结果，最后收回顶部。
final class TalkHUD {
    private let panel: TopPanel
    private let model = HUDModel()
    private var hideWork: DispatchWorkItem?
    private var pending: [Float] = []
    /// 正在录音（浮窗长出来的动画可能还没播完，不能拿 model.state 判断）。
    private var recording = false

    var windowNumber: Int { panel.windowNumber }

    /// 窗口固定这么大，岛在里面贴着顶边变大变小；透明的部分不接鼠标。
    private static let size = NSSize(width: 640, height: 150)

    init() {
        panel = TopPanel(contentRect: NSRect(origin: .zero, size: TalkHUD.size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar                       // 盖在菜单栏上面
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
    }

    /// 开始录音。
    func show() {
        hideWork?.cancel()
        pending.removeAll()
        model.levels = Array(repeating: 0, count: HUDModel.barCount)
        model.start = Date()
        recording = true
        present(.recording)
    }

    /// 录音时喂进来的音量（0～1）。每凑够几个取最大值推一格，波形从右往左走。
    func pushLevel(_ level: Float) {
        guard recording else { return }
        pending.append(level)
        guard pending.count >= 4 else { return }
        model.levels.removeFirst()
        model.levels.append(CGFloat(pending.max() ?? 0))
        pending.removeAll()
    }

    /// 正在识别。
    func showLoading() { hideWork?.cancel(); present(.recognizing) }

    /// 显示一行文字，seconds 秒后收回（0 表示一直显示到下一次调用）。
    /// detail 是文字右边的小标签；success 为真时标签是绿色的"已完成"样式。
    func showText(_ text: String, detail: String = "", success: Bool = false, warning: Bool = false, seconds: Double) {
        hideWork?.cancel()
        present(.message(text: text, detail: detail, success: success, warning: warning))
        if seconds > 0 {
            let w = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
        }
    }

    func hide() {
        hideWork?.cancel()
        recording = false
        guard model.state != .hidden else { return }
        model.state = .hidden
        // 等收回刘海的动画播完再把窗口拿掉
        let w = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    private func present(_ state: HUDModel.State) {
        recording = state == .recording
        let wasHidden = !panel.isVisible
        if wasHidden, let screen = NSScreen.main {
            model.geometry = HUDGeometry(screen: screen)
            let f = screen.frame
            panel.setFrame(NSRect(x: f.midX - TalkHUD.size.width / 2, y: f.maxY - TalkHUD.size.height,
                                  width: TalkHUD.size.width, height: TalkHUD.size.height), display: false)
            model.state = .hidden                       // 先以刘海大小出现，再长出来
            panel.orderFrontRegardless()
            if UserDefaults.standard.bool(forKey: "debugHooks") {
                Log.write("浮窗：刘海宽 \(Int(model.geometry.notchWidth))，顶部高 \(Int(model.geometry.topHeight))，窗口 \(panel.frame)，可见 \(panel.isVisible)")
            }
            DispatchQueue.main.async { [weak self] in self?.model.state = state }
        } else {
            panel.orderFrontRegardless()
            model.state = state
        }
    }
}

/// 允许贴着屏幕最顶边（盖住菜单栏）的面板。
private final class TopPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// 屏幕顶部的几何：刘海宽高。没有刘海的屏幕按菜单栏高度、一个小宽度处理。
struct HUDGeometry: Equatable {
    var notchWidth: CGFloat = 0
    var topHeight: CGFloat = 24
    var hasNotch: Bool { notchWidth > 0 }

    init() {}
    init(screen: NSScreen) {
        let top = screen.safeAreaInsets.top
        if top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            notchWidth = max(0, screen.frame.width - l.width - r.width)
            topHeight = top
        } else {
            notchWidth = 0
            topHeight = max(22, NSApp.mainMenu?.menuBarHeight ?? 24)
        }
    }
}

final class HUDModel: ObservableObject {
    static let barCount = 22
    enum State: Equatable {
        case hidden, recording, recognizing
        case message(text: String, detail: String, success: Bool, warning: Bool)
    }
    @Published var state = State.hidden
    @Published var levels: [CGFloat] = Array(repeating: 0, count: HUDModel.barCount)
    @Published var geometry = HUDGeometry()
    var start = Date()
}

/// 刘海延伸出来的形状：顶边平直贴屏幕，两个上角向外反卷（设计稿 12 px 的内凹圆角）和屏幕边缘接上，下面两个角是圆的。
/// flare 画在矩形左右两边以内，所以内容的左右边距要算上它。
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    var flare: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, flare) }
        set { bottomRadius = newValue.first; flare = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let f = min(flare, rect.height / 2)
        let r = min(bottomRadius, rect.height - f, (rect.width - 2 * f) / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addArc(tangent1End: CGPoint(x: rect.minX + f, y: rect.minY), tangent2End: CGPoint(x: rect.minX + f, y: rect.maxY), radius: f)
        p.addArc(tangent1End: CGPoint(x: rect.minX + f, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX - f, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - f, y: rect.minY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX - f, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: f)
        p.closeSubpath()
        return p
    }
}

/// 浮窗里的颜色。底是纯黑，半透明的彩色在 sRGB 里先叠好（和设计稿一样，不受显示器色彩空间混色影响）。
private enum HUDColor {
    static func srgb(_ hex: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255 * a, green: Double(hex >> 8 & 0xFF) / 255 * a, blue: Double(hex & 0xFF) / 255 * a)
    }
    static let red = srgb(0xFF3B30)
    static let redRing = srgb(0xFF3B30, 0.25)      // rgba(255,59,48,.25) 叠在黑底上
    static let green = srgb(0x32D74B)
    static let greenBG = srgb(0x32D74B, 0.14)      // rgba(50,215,75,.14)
    static let greyBG = srgb(0xFFFFFF, 0.12)
}

struct HUDView: View {
    @ObservedObject var model: HUDModel

    private var open: Bool { model.state != .hidden }
    private var g: HUDGeometry { model.geometry }
    /// 内容那一行的高度（在刘海下面）。设计稿：岛高 78 = 顶部 32 + 46。
    private let rowHeight: CGFloat = 46
    private let flare: CGFloat = 12

    /// 每种状态的左右内边距（设计稿 .island 的 padding，不含反卷）。
    private var insets: (CGFloat, CGFloat) {
        switch model.state {
        case .hidden, .recording: return (14, 18)
        case .recognizing: return (14, 22)
        case .message: return (22, 16)
        }
    }

    var body: some View {
        let f = open ? flare : 6
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                IslandShape(bottomRadius: open ? 26 : (g.hasNotch ? 10 : 12), flare: f)
                    .fill(Color.black)
                content
                    .fixedSize()
                    .frame(height: rowHeight)
                    .padding(.leading, f + insets.0).padding(.trailing, f + insets.1)
                    .opacity(open ? 1 : 0)
            }
            .frame(width: open ? nil : max(g.notchWidth, 120) + 2 * f,
                   height: open ? g.topHeight + rowHeight : g.topHeight)
            .frame(minWidth: g.notchWidth + 2 * f)
            .fixedSize()
            .opacity(open || g.hasNotch ? 1 : 0)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.38, dampingFraction: 0.78), value: model.state)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .hidden:
            Color.clear.frame(width: 1)
        case .recording:
            HStack(spacing: 12) {
                MicGlyph().frame(width: 13, height: 13)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(HUDColor.red))
                    .background(Circle().fill(HUDColor.redRing).padding(-4))
                Waveform(levels: model.levels)
                TimelineView(.periodic(from: model.start, by: 0.25)) { context in
                    let s = Int(max(0, context.date.timeIntervalSince(model.start)))
                    Text(String(format: "%d:%02d", s / 60, s % 60))
                        .font(Theme.ui(13).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.6))
                        .frame(width: 34, alignment: .trailing)
                }
            }
            .transition(.opacity)
        case .recognizing:
            HStack(spacing: 11) {
                Spinner().frame(width: 28)
                Text("正在识别…").font(Theme.ui(14, .medium)).foregroundStyle(.white)
                    .frame(width: 96, alignment: .leading)
                // 刚才录下的波形，压扁变淡，留个印子
                Waveform(levels: model.levels, opacity: 0.28, scale: 0.5)
                    .frame(width: 96, alignment: .leading).clipped()
            }
            .transition(.opacity)
        case .message(let text, let detail, let success, let warning):
            let shown = text.count > 28 ? String(text.prefix(27)) + "…" : text   // 岛按内容定宽，太长的手动截断
            // SwiftUI 会把行尾的全角标点（？。）压掉半个字宽，设计稿（浏览器）不压；按完整字宽定宽。
            let width = NSAttributedString(string: shown, attributes: [.font: Theme.nsUI(15, .medium), .kern: 0.2]).size().width
            HStack(spacing: 14) {
                Text(shown)
                    .font(Theme.ui(15, .medium)).tracking(0.2)
                    .foregroundStyle(warning ? Theme.amber : Color.white)
                    .lineLimit(1)
                    .frame(width: ceil(width), alignment: .leading)
                if !detail.isEmpty { Badge(text: detail, success: success) }
            }
            .transition(.opacity)
        }
    }
}

/// 设计稿的话筒：实心话筒头 + 描边的托架和支杆（14×14 网格）。
private struct MicGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 14
            ctx.scaleBy(x: k, y: k)
            ctx.fill(Path(roundedRect: CGRect(x: 4.9, y: 1.4, width: 4.2, height: 7.4), cornerRadius: 2.1), with: .color(.white))
            var p = Path()
            p.addArc(center: CGPoint(x: 7, y: 6.8), radius: 4.1, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            p.move(to: CGPoint(x: 7, y: 11)); p.addLine(to: CGPoint(x: 7, y: 12.8))
            ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
    }
}

/// 设计稿的转圈：8 根短条，透明度依次升高，每 0.1 秒转一格。
private struct Spinner: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate * 10) % 8
            Canvas { ctx, size in
                let k = size.width / 20
                ctx.scaleBy(x: k, y: k)
                for i in 0..<8 {
                    var c = ctx
                    c.translateBy(x: 10, y: 10)
                    c.rotate(by: .degrees(Double(i + step) * 45))
                    c.translateBy(x: -10, y: -10)
                    c.fill(Path(roundedRect: CGRect(x: 9, y: 1.5, width: 2, height: 5), cornerRadius: 1),
                           with: .color(.white.opacity(0.18 + Double(i) * 0.11)))
                }
            }
            .frame(width: 20, height: 20)
        }
    }
}

/// 结果右边的小胶囊："已输入"是绿色带勾，其余（比如"已复制"）是灰色。
private struct Badge: View {
    let text: String
    let success: Bool

    var body: some View {
        HStack(spacing: 5) {
            if success { Check().frame(width: 14, height: 14) }
            Text(text).font(Theme.ui(12, .medium))
        }
        .foregroundStyle(success ? HUDColor.green : Color.white.opacity(0.7))
        .padding(.leading, success ? 6 : 9).padding(.trailing, 9).frame(height: 24)
        .background(Capsule().fill(success ? HUDColor.greenBG : HUDColor.greyBG))
        .fixedSize()
    }

    /// 绿色实心圆 + 白勾（SF 的 checkmark.circle.fill 勾是镂空的，和设计稿不一样）。
    private struct Check: View {
        var body: some View {
            Canvas { ctx, size in
                let k = size.width / 14
                ctx.scaleBy(x: k, y: k)
                ctx.fill(Path(ellipseIn: CGRect(x: 0.5, y: 0.5, width: 13, height: 13)), with: .color(HUDColor.green))
                var p = Path()
                p.move(to: CGPoint(x: 4.2, y: 7.2)); p.addLine(to: CGPoint(x: 6.1, y: 9.1)); p.addLine(to: CGPoint(x: 9.9, y: 5.1))
                ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// 一排跟着音量跳的白色竖条（设计稿：3 宽、间距 2.5、最高 28，两头各 3 根淡一些），最新的在右边。
/// 没有声音时保持 3 的高度。
private struct Waveform: View {
    let levels: [CGFloat]
    var opacity: Double = 1
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(levels.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.white.opacity(opacity * (i < 3 || i >= levels.count - 3 ? 0.45 : 1)))
                    .frame(width: 3, height: max(3, 28 * scale * min(1, max(0, levels[i]))))
            }
        }
        .frame(height: 28)
        .animation(.easeOut(duration: 0.08), value: levels)
    }
}
