import Foundation

/// 不让遥控器的按键打到当前窗口。
///
/// 做法：给"这一支设备"设置系统的按键重映射（和 `hidutil property --set UserKeyMapping` 同一个机制），
/// 把指定的键映射到一个"无事件"的用途上。只对匹配厂商号+产品号的设备生效，不影响电脑自己的键盘。
/// 不需要 root，也不需要额外权限。映射挂在设备的系统服务上，设备断开重连后会丢，所以每次连上都要重新设置。
/// RemoteMonitor 读的是设备的原始报告，在重映射之前，所以照样能看到每个键。
public enum KeyBlocker {
    /// 键盘页用途 0 = "无事件"。
    static let noEvent: UInt64 = 0x7_0000_0000

    /// keys：要拦截的信号（任意用途页）。传空数组就是撤掉拦截。
    public static func apply(config: RemoteConfig, keys: [RemoteKey], completion: ((_ ok: Bool, _ detail: String) -> Void)? = nil) {
        let mapping: [[String: UInt64]] = keys.map {
            ["HIDKeyboardModifierMappingSrc": UInt64($0.page) << 32 | UInt64($0.usage), "HIDKeyboardModifierMappingDst": noEvent]
        }
        let matching: [String: Int] = ["VendorID": config.vendorID, "ProductID": config.productID]
        guard let m = try? JSONSerialization.data(withJSONObject: matching),
              let s = try? JSONSerialization.data(withJSONObject: ["UserKeyMapping": mapping]) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
            p.arguments = ["property", "--matching", String(data: m, encoding: .utf8)!, "--set", String(data: s, encoding: .utf8)!]
            let pipe = Pipe()
            p.standardOutput = pipe; p.standardError = pipe
            var ok = false
            var detail = ""
            do {
                try p.run()
                let out = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                ok = p.terminationStatus == 0
                detail = String(data: out, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            } catch { detail = "\(error)" }
            DispatchQueue.main.async { completion?(ok, detail) }
        }
    }
}
