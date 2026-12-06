import CryptoKit
import Foundation

/// 安装虚拟声卡 BlackHole 2ch（豆包输入法用遥控器麦克风时需要它，见 RemoteMic）。
///
/// 不把 BlackHole 打进 App（它是 GPL v3），而是点“安装”时从官方地址下载固定版本的安装包，
/// 核对 SHA-256 和开发者签名后，用管理员权限交给系统安装器（scripts/vmic-install.sh）。
/// 版本和校验值写死：官方换了文件就校验失败、不装，要更新这里的版本号和校验值。
enum VirtualMic {
    static let version = "0.7.1"
    static let url = URL(string: "https://existential.audio/downloads/BlackHole2ch-0.7.1.pkg")!
    static let sha256 = "57b540f27a3e29c37e310e01bee0fdfab76733087e47f997ef9dccf851400dcf"

    static var isInstalled: Bool { RemoteMic.isAvailable }

    /// 下载 → 核对 → 安装 → 等新声卡出现。stage 在主线程报告进度文字；completion 在主线程，nil 表示装好了。
    static func install(stage: @escaping (String) -> Void, completion: @escaping (String?) -> Void) {
        stage("正在下载 BlackHole \(version)…")
        Log.write("虚拟声卡：开始下载 \(url.absoluteString)")
        URLSession.shared.downloadTask(with: url) { tmp, response, error in
            func fail(_ text: String) {
                Log.write("虚拟声卡：\(text)")
                DispatchQueue.main.async { completion(text) }
            }
            guard let tmp, error == nil, (response as? HTTPURLResponse)?.statusCode == 200 else {
                return fail("下载失败：\(error?.localizedDescription ?? "服务器返回 \((response as? HTTPURLResponse)?.statusCode ?? 0)")")
            }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("OpenRemote-vmic-\(UUID().uuidString)")
            let pkg = dir.appendingPathComponent("BlackHole2ch-\(version).pkg")
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: tmp, to: pkg)
            } catch { return fail("保存安装包失败：\(error.localizedDescription)") }
            guard let data = try? Data(contentsOf: pkg),
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
                try? FileManager.default.removeItem(at: dir)
                return fail("下载的安装包校验不符，没有安装")
            }
            DispatchQueue.main.async {
                stage("正在安装（需要管理员密码）…")
                AdminScript.run("vmic-install", args: [pkg.path, sha256],
                                prompt: "OpenRemoteVoice 要安装虚拟声卡 BlackHole（会重启系统音频，正在播放的声音断一下）。") { problem in
                    try? FileManager.default.removeItem(at: dir)
                    if let problem { Log.write("虚拟声卡安装：\(problem)"); completion(problem); return }
                    stage("正在等待声卡出现…")
                    waitForDevice(tries: 20) { ok in
                        Log.write("虚拟声卡安装：\(ok ? "完成" : "装好了但没看到声卡")")
                        completion(ok ? nil : "装好了，但还没看到 BlackHole 声卡，稍等几秒或重启电脑")
                    }
                }
            }
        }.resume()
    }

    /// 系统音频服务重启后声卡要过一两秒才出现，每 0.5 秒看一次。
    private static func waitForDevice(tries: Int, done: @escaping (Bool) -> Void) {
        if RemoteMic.isAvailable { done(true); return }
        guard tries > 0 else { done(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { waitForDevice(tries: tries - 1, done: done) }
    }
}
