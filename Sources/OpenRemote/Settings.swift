import Foundation
import RemoteKit

/// 语音识别的设置。密钥存在 keys.json（权限 600，每种协议各一份），其余存在 App 自己的偏好设置里。
enum SpeechSettings {
    private static let d = UserDefaults.standard

    /// OpenAI 兼容协议下常见的服务。选了只是帮忙填地址和模型，之后都可以改。
    struct Preset: Identifiable, Hashable {
        let id: String, name: String, baseURL: String, model: String
    }
    static let presets = [
        Preset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "whisper-1"),
        Preset(id: "groq", name: "Groq", baseURL: "https://api.groq.com/openai/v1", model: "whisper-large-v3-turbo"),
        Preset(id: "siliconflow", name: "硅基流动", baseURL: "https://api.siliconflow.cn/v1", model: "FunAudioLLM/SenseVoiceSmall"),
    ]

    /// 菜单里改了开关时发出，设置窗口据此刷新。
    static let changed = Notification.Name("OpenRemote.speechSettingsChanged")

    static var enabled: Bool {
        get { d.bool(forKey: "speechEnabled") }
        set { d.set(newValue, forKey: "speechEnabled") }
    }

    /// 识别出文字后，直接输入到当前光标所在的位置。
    static var typeText: Bool {
        get { d.object(forKey: "speechTypeText") as? Bool ?? true }
        set { d.set(newValue, forKey: "speechTypeText") }
    }

    /// 语音键交给豆包输入法：按住语音键 = 豆包听写（Mac 麦克风），不用这里的识别服务。
    static var voiceKeyUsesIME: Bool {
        get { d.bool(forKey: "voiceKeyUsesIME") }
        set { d.set(newValue, forKey: "voiceKeyUsesIME") }
    }

    private static func account(_ kind: SpeechProtocol) -> String {
        kind == .azure ? "azure-speech-key" : "openai-compatible-key"
    }

    /// 密钥文件：~/Library/Application Support/OpenRemote/keys.json，权限 600（只有当前用户能读）。
    /// 不用钥匙串：每次重新签名后系统都会弹窗要求授权访问。
    static let keysURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenRemote/keys.json")

    private static func loadKeys() -> [String: String] {
        guard let data = try? Data(contentsOf: keysURL),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return dict
    }

    static func key(for kind: SpeechProtocol) -> String { loadKeys()[account(kind)] ?? "" }

    static func setKey(_ value: String, for kind: SpeechProtocol) {
        var keys = loadKeys()
        keys[account(kind)] = value.isEmpty ? nil : value
        let fm = FileManager.default
        try? fm.createDirectory(at: keysURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONSerialization.data(withJSONObject: keys, options: [.prettyPrinted, .sortedKeys]) else { return }
        // 先以 600 建好空文件再写，避免内容在别人可读的权限下落盘。
        if !fm.fileExists(atPath: keysURL.path) { fm.createFile(atPath: keysURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keysURL.path)
        if let h = try? FileHandle(forWritingTo: keysURL) {
            try? h.truncate(atOffset: 0); try? h.write(contentsOf: data); try? h.close()
        }
    }

    /// 当前生效的配置（含密钥文件里的密钥）。
    static var config: SpeechServiceConfig {
        get {
            let kind = SpeechProtocol(rawValue: d.string(forKey: "speechProtocol") ?? "") ?? .azure
            var endpoint = d.string(forKey: "speechAzureEndpoint") ?? ""
            let region = d.string(forKey: "speechRegion") ?? ""
            // 旧版本的"中国区账号"开关，换算成自定义地址。
            if endpoint.isEmpty, d.bool(forKey: "speechChinaCloud"), !region.isEmpty { endpoint = "https://\(region).stt.speech.azure.cn" }
            return SpeechServiceConfig(kind: kind, key: key(for: kind), language: d.string(forKey: "speechLanguage") ?? "zh-CN",
                                       region: region, azureEndpoint: endpoint,
                                       baseURL: d.string(forKey: "speechBaseURL") ?? "", model: d.string(forKey: "speechModel") ?? "")
        }
        set {
            d.set(newValue.kind.rawValue, forKey: "speechProtocol")
            d.set(newValue.language.isEmpty ? "zh-CN" : newValue.language, forKey: "speechLanguage")
            d.set(newValue.region, forKey: "speechRegion")
            d.set(newValue.azureEndpoint, forKey: "speechAzureEndpoint")
            d.removeObject(forKey: "speechChinaCloud")
            d.set(newValue.baseURL, forKey: "speechBaseURL")
            d.set(newValue.model, forKey: "speechModel")
            setKey(newValue.key, for: newValue.kind)
        }
    }

    /// 开启且配置完整才会上传音频去识别。
    static var active: Bool { enabled && config.isComplete }
}
