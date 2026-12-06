import SwiftUI

/// 菜单顶部设备头的状态：一行字 + 圆点颜色。
final class MenuStatus: ObservableObject {
    enum Kind { case connected, idle, recording, warning }
    @Published private(set) var text = ""
    @Published private(set) var kind = Kind.idle

    func set(_ text: String, _ kind: Kind) {
        if self.text != text { self.text = text }
        if self.kind != kind { self.kind = kind }
    }
}

/// 菜单第一行：小遥控器、设备名、状态（绿点已连接 / 灰点未连接 / 红点正在说话 / 橙点要处理）。
struct MenuHeader: View {
    /// 设计稿菜单宽 272；头部 45.5 高——系统菜单顶边距和分隔线都比设计稿的 CSS 多约 1.5，这样头部下面那条分隔线正好落在设计稿的位置。
    static let size = NSSize(width: 272, height: 45.5)
    @ObservedObject var status: MenuStatus

    private var dot: Color {
        switch status.kind {
        case .connected: return Theme.green
        case .idle: return Theme.text3
        case .recording: return Theme.red
        case .warning: return Theme.amber
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            MiniRemoteIcon(size: 30, corner: 8, shell: CGSize(width: 9, height: 22))
            VStack(alignment: .leading, spacing: 2) {
                Text("天猫魔盒 M17S").font(Theme.ui(13.5, .semibold))
                HStack(spacing: 5) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    Text(status.text).font(Theme.ui(11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 14).padding(.trailing, 12)
        .frame(width: MenuHeader.size.width, height: MenuHeader.size.height, alignment: .leading)
    }
}
