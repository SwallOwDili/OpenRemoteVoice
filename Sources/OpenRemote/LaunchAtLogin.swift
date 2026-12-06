import Foundation
import ServiceManagement

/// 登录时自动打开：用系统的登录项（SMAppService.mainApp，macOS 13 起），不装辅助程序、不写 LaunchAgent。
/// 开关状态以系统为准（用户也可能在「系统设置 › 通用 › 登录项」里改），所以每次都现读，不自己存。
final class LaunchAtLogin: ObservableObject {
    enum State { case off, on, needsApproval }

    @Published private(set) var state = State.off
    /// 上一次开/关失败的原因，给界面显示。
    @Published private(set) var error: String?

    init() { refresh() }

    func refresh() {
        let s: State
        switch SMAppService.mainApp.status {
        case .enabled: s = .on
        case .requiresApproval: s = .needsApproval
        // 从没注册过的应用读出来是 notFound，并不代表注册不了；当"未开启"，真失败时 set() 会给出原因
        default: s = .off
        }
        if s != state { state = s }
    }

    var isOn: Bool { state == .on || state == .needsApproval }

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
            Log.write(on ? "登录时自动打开：已开启" : "登录时自动打开：已关闭")
        } catch {
            self.error = (error as NSError).localizedDescription
            Log.write("登录时自动打开：\(on ? "开启" : "关闭")失败（\((error as NSError).code)）")
        }
        refresh()
    }

    /// 打开「系统设置 › 通用 › 登录项」，需要用户批准时用。
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
