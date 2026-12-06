import Foundation

/// 两个系统蓝牙服务（bluetoothd）的调试设置，都写在 /Library/Preferences/com.apple.MobileBluetooth.debug.plist。
/// 分组名和键名是反汇编 bluetoothd 确认的。详见 docs/蓝牙对接说明书.md。
///
/// 开和关都要管理员权限（写 /Library/Preferences 并重启系统蓝牙服务），由系统弹窗让用户输密码，App 本身不提权。
/// 实际干活的是打进 App 里的 scripts/*.sh，和手动运行的是同一份。
enum BluetoothTweak: String {
    /// 配对兼容模式：SMP.DisableCTKD。遥控器是蓝牙 4.0 的老固件，macOS 默认的配对请求里带"跨传输密钥派生"标志位，遥控器以"参数无效"拒绝配对。
    case pairing
    /// 语音完整传输：LE.AllowAllConnectionParameterUpdates。macOS 默认把遥控器每次连接事件压到 2.5 毫秒，每 15 毫秒只送得过 2 条报告，
    /// 三分之二的语音被遥控器丢掉；打开后接受遥控器自己请求的参数（事件最长 7.5 毫秒），语音完整送到。
    case voice

    static let plist = "/Library/Preferences/com.apple.MobileBluetooth.debug.plist"

    private var section: String { self == .pairing ? "SMP" : "LE" }
    private var key: String { self == .pairing ? "DisableCTKD" : "AllowAllConnectionParameterUpdates" }
    private var scripts: (on: String, off: String) {
        self == .pairing ? ("bt-ctkd-off", "bt-ctkd-restore") : ("bt-voice-fast", "bt-voice-fast-restore")
    }
    var title: String { self == .pairing ? "配对兼容模式" : "语音完整传输" }

    /// 这个文件普通用户可读。
    var isOn: Bool {
        guard let d = NSDictionary(contentsOfFile: Self.plist), let group = d[section] as? [String: Any], let v = group[key] else { return false }
        return (v as? Bool) ?? ((v as? Int).map { $0 != 0 } ?? false)
    }

    /// 打开或关闭。会弹系统的管理员密码框；结束后在主线程回调，nil 表示成功，否则是原因（"已取消"表示用户取消了）。
    func set(_ on: Bool, completion: @escaping (String?) -> Void) {
        let title = self.title
        AdminScript.run(on ? scripts.on : scripts.off, prompt: "OpenRemoteVoice 要\(on ? "打开" : "关闭")\(title)（会重启系统蓝牙，键盘鼠标断开几秒）。") { problem in
            Log.write("蓝牙\(title)\(on ? "打开" : "关闭")：\(problem ?? "完成")")
            completion(problem)
        }
    }
}

/// 用管理员权限运行打进 App 里的一个脚本（系统弹密码框，App 本身不提权）。结束后在主线程回调：nil 成功，"已取消"，或别的原因。
enum AdminScript {
    static func run(_ name: String, args: [String] = [], prompt: String, completion: @escaping (String?) -> Void) {
        guard let script = Bundle.main.path(forResource: name, ofType: "sh") else {
            completion("App 里缺少 \(name).sh，请重新编译安装")
            return
        }
        let argText = ([script] + args).map { "quoted form of \"\($0)\"" }.joined(separator: " & \" \" & ")
        let source = "do shell script \"/bin/zsh \" & \(argText) with administrator privileges with prompt \"\(prompt)\""
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", source]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = Pipe()
            var problem: String?
            do {
                try p.run()
                p.waitUntilExit()
                if p.terminationStatus != 0 {
                    let text = (String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    problem = text.contains("-128") ? "已取消" : (text.isEmpty ? "执行失败" : text)
                }
            } catch { problem = "执行失败：\(error.localizedDescription)" }
            DispatchQueue.main.async { completion(problem) }
        }
    }
}

/// 语音掉速时自动重连遥控器。
///
/// 蓝牙键盘、鼠标重连后，系统会把遥控器的连接调回慢速，只能送约三分之一的语音（见 docs/蓝牙对接说明书.md 7.x）。
/// 恢复办法是重启系统蓝牙服务，让遥控器重新连上、重新申请快速连接。重启要 root：打开这个功能时输一次密码，
/// 加一条 sudo 规则，只允许当前用户免密码运行 `/usr/bin/killall bluetoothd` 这一条命令（scripts/bt-auto-recover-on.sh）。
enum BluetoothAutoRecover {
    static let rulePath = "/etc/sudoers.d/openremote-bluetooth"
    /// /etc/sudoers.d 目录普通用户可列出，规则文件本身不可读，只看在不在。
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: rulePath) }

    static func set(_ on: Bool, completion: @escaping (String?) -> Void) {
        AdminScript.run(on ? "bt-auto-recover-on" : "bt-auto-recover-off", args: on ? [NSUserName()] : [],
                        prompt: on ? "OpenRemoteVoice 要允许自己在遥控器语音掉速时自动重启系统蓝牙（只放开这一条命令）。" : "OpenRemoteVoice 要撤销自动重启系统蓝牙的权限。") { problem in
            Log.write("自动重连遥控器\(on ? "打开" : "关闭")：\(problem ?? "完成")")
            completion(problem)
        }
    }

    /// 免密码重启系统蓝牙服务。返回 nil 表示已重启，否则是原因。
    static func restartBluetooth() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", "/usr/bin/killall", "bluetoothd"]
        p.standardOutput = FileHandle.nullDevice
        let err = Pipe()
        p.standardError = err
        do { try p.run() } catch { return "运行 sudo 失败：\(error.localizedDescription)" }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let text = (String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "重启失败（\(p.terminationStatus)）" : text
        }
        return nil
    }
}
