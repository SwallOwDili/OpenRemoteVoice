import Foundation

/// 对外事件：用系统的"分布式通知"广播，任何进程都能订阅，不需要任何权限。
///
/// 选它的理由：订阅方只要几行代码（Swift/ObjC/Python 都行），不用管连接、重连、谁先启动。
/// 局限：只是广播，不保证送达；新启动的订阅方拿不到"当前是否正在说话"；本机任何进程都能伪造同名通知。
/// 对"按住说话"够用。以后要传语音数据或要可靠送达，再换成本地 socket。
public enum RemoteEvent {
    /// 事件名前缀，和 App 的包名一致。
    public static let prefix = "io.github.SwallOwDili.OpenRemote"
    public static let talkBegan = prefix + ".talk.began"
    /// userInfo: seconds（按住时长）、reason（released/disconnected/simulated）、voiceBytes
    public static let talkEnded = prefix + ".talk.ended"
    /// userInfo: page、usage、name、down（"1"/"0"）
    public static let key = prefix + ".key"
    /// 识别出的按法（一组按键结束后发一次）。userInfo: page、usage、name、kind（short/long/multi）、count（按了几下）
    public static let press = prefix + ".press"
    /// userInfo: connected（"1"/"0"）
    public static let connection = prefix + ".connection"
    /// 松开语音键后识别出的文字（只有在 App 里配置并开启了语音识别才会发）。userInfo: text、seconds、confidence
    public static let speechRecognized = prefix + ".speech.recognized"

    public static func post(_ name: String, _ info: [String: String] = [:]) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(name), object: nil, userInfo: info, deliverImmediately: true)
    }
}

/// 订阅方用的小封装。这样用：
///
///     let sub = RemoteSubscriber()
///     sub.onTalkBegan = { 开始收音 }
///     sub.onTalkEnded = { seconds, reason in 停止收音 }
///     sub.start()
public final class RemoteSubscriber {
    public var onTalkBegan: (() -> Void)?
    public var onTalkEnded: ((_ seconds: Double, _ reason: String) -> Void)?
    public var onKey: ((_ name: String, _ down: Bool) -> Void)?
    /// kind：short / long / multi；count：连着按了几下（短按、长按是 1）。
    public var onPress: ((_ name: String, _ kind: String, _ count: Int) -> Void)?
    public var onConnection: ((_ connected: Bool) -> Void)?
    public var onSpeech: ((_ text: String) -> Void)?
    private var tokens: [NSObjectProtocol] = []

    public init() {}

    public func start() {
        let c = DistributedNotificationCenter.default()
        func on(_ name: String, _ body: @escaping ([AnyHashable: Any]) -> Void) {
            tokens.append(c.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { body($0.userInfo ?? [:]) })
        }
        on(RemoteEvent.talkBegan) { [weak self] _ in self?.onTalkBegan?() }
        on(RemoteEvent.talkEnded) { [weak self] i in
            self?.onTalkEnded?(Double(i["seconds"] as? String ?? "") ?? 0, i["reason"] as? String ?? "")
        }
        on(RemoteEvent.key) { [weak self] i in self?.onKey?(i["name"] as? String ?? "?", i["down"] as? String == "1") }
        on(RemoteEvent.press) { [weak self] i in
            self?.onPress?(i["name"] as? String ?? "?", i["kind"] as? String ?? "", Int(i["count"] as? String ?? "") ?? 0)
        }
        on(RemoteEvent.connection) { [weak self] i in self?.onConnection?(i["connected"] as? String == "1") }
        on(RemoteEvent.speechRecognized) { [weak self] i in self?.onSpeech?(i["text"] as? String ?? "") }
    }

    public func stop() {
        tokens.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        tokens.removeAll()
    }
}
