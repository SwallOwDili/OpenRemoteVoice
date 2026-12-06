import Foundation

/// 识别接口的协议。同一种协议下可以换不同厂商（换地址、密钥、模型即可）。
public enum SpeechProtocol: String, CaseIterable, Sendable {
    /// Azure Speech 的"短音频"接口（单次最长 60 秒）。
    case azure
    /// OpenAI 的 /audio/transcriptions 接口。很多厂商和本地服务都兼容这个协议。
    case openAI
}

public struct SpeechServiceConfig: Equatable, Sendable {
    public var kind: SpeechProtocol
    /// 密钥。OpenAI 兼容协议下可以为空（本地服务通常不需要）。
    public var key: String
    /// 识别语言，例如 zh-CN。
    public var language: String
    /// Azure：区域，例如 eastasia。
    public var region: String
    /// Azure：自定义地址（中国区、私有部署、同协议的其他服务）。填了就不用区域。
    public var azureEndpoint: String
    /// OpenAI 兼容：接口地址，例如 https://api.openai.com/v1。
    public var baseURL: String
    /// OpenAI 兼容：模型名。
    public var model: String

    public init(kind: SpeechProtocol, key: String = "", language: String = "zh-CN", region: String = "",
                azureEndpoint: String = "", baseURL: String = "", model: String = "") {
        self.kind = kind; self.key = key; self.language = language; self.region = region
        self.azureEndpoint = azureEndpoint; self.baseURL = baseURL; self.model = model
    }

    public var isComplete: Bool {
        switch kind {
        case .azure: return !key.isEmpty && endpoint != nil
        case .openAI: return endpoint != nil && !model.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// 实际请求的地址。配置不完整或格式不对时为 nil。
    public var endpoint: URL? {
        switch kind {
        case .azure:
            let path = "/speech/recognition/conversation/cognitiveservices/v1"
            var c: URLComponents
            let custom = azureEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            if !custom.isEmpty {
                guard let u = Self.webURL(custom), let parsed = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return nil }
                c = parsed
                if c.path.isEmpty || c.path == "/" { c.path = path }
            } else {
                let r = region.trimmingCharacters(in: .whitespaces).lowercased()
                guard !r.isEmpty, r.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
                c = URLComponents()
                c.scheme = "https"; c.host = "\(r).stt.speech.microsoft.com"; c.path = path
            }
            var items = (c.queryItems ?? []).filter { !["language", "format", "profanity"].contains($0.name) }
            items += [.init(name: "language", value: language), .init(name: "format", value: "detailed"), .init(name: "profanity", value: "raw")]
            c.queryItems = items
            return c.url
        case .openAI:
            var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            while base.hasSuffix("/") { base.removeLast() }
            if base.hasSuffix("/audio/transcriptions") { return Self.webURL(base) }
            return Self.webURL(base + "/audio/transcriptions")
        }
    }

    /// 地址不是 https、也不是本机时，密钥和语音会明文传输。
    public var isPlaintext: Bool {
        guard let u = endpoint, u.scheme == "http" else { return false }
        return !["127.0.0.1", "localhost", "::1"].contains(u.host ?? "")
    }

    private static func webURL(_ s: String) -> URL? {
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = u.host, !host.isEmpty else { return nil }
        return u
    }
}

public enum SpeechRecognitionError: Error, CustomStringConvertible {
    case notConfigured, http(Int, String), network(String), badResponse

    public var description: String {
        switch self {
        case .notConfigured: return "识别服务没有配置好"
        case .http(401, _), .http(403, _): return "密钥或地址不对（服务拒绝了请求）"
        case .http(404, _): return "地址或模型不对（HTTP 404）"
        case .http(429, _): return "请求太频繁或额度用完了（HTTP 429），稍后再试"
        case .http(let code, let message): return message.isEmpty ? "服务返回 HTTP \(code)" : "服务返回 HTTP \(code)：\(message)"
        case .network(let m): return "网络错误：\(m)"
        case .badResponse: return "服务返回了看不懂的内容"
        }
    }
}

public enum SpeechRecognizer {
    public typealias Outcome = Result<(text: String, confidence: Double?), SpeechRecognitionError>

    /// 识别一段 16 kHz 单声道 16 位的 WAV。没听出内容时返回空字符串。回调在主线程。
    public static func recognize(wav: Data, config: SpeechServiceConfig, completion: @escaping (Outcome) -> Void) {
        guard config.isComplete, let url = config.endpoint else { completion(.failure(.notConfigured)); return }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        switch config.kind {
        case .azure:
            req.setValue(config.key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
            req.setValue("audio/wav; codecs=audio/pcm; samplerate=16000", forHTTPHeaderField: "Content-Type")
            req.httpBody = wav
        case .openAI:
            if !config.key.isEmpty { req.setValue("Bearer \(config.key)", forHTTPHeaderField: "Authorization") }
            let boundary = "openremote-\(UUID().uuidString)"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var body = Data()
            func field(_ name: String, _ value: String) {
                body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
            }
            field("model", config.model.trimmingCharacters(in: .whitespaces))
            // 这个协议的语言是两个字母的代码（zh、en、ja）。
            let lang = config.language.split(separator: "-").first.map { $0.lowercased() } ?? ""
            if !lang.isEmpty { field("language", lang) }
            field("response_format", "json")
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
            body.append(wav)
            body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
            req.httpBody = body
        }
        let kind = config.kind
        URLSession.shared.dataTask(with: req) { data, response, error in
            let result: Outcome
            if let error { result = .failure(.network(error.localizedDescription)) }
            else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                result = .failure(.http(http.statusCode, errorMessage(data)))
            } else if let data, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                result = kind == .azure ? parseAzure(j) : parseOpenAI(j)
            } else { result = .failure(.badResponse) }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    private static func parseAzure(_ j: [String: Any]) -> Outcome {
        guard let status = j["RecognitionStatus"] as? String else { return .failure(.badResponse) }
        if status == "Success" {
            let best = (j["NBest"] as? [[String: Any]])?.first
            let text = (best?["Display"] as? String) ?? (j["DisplayText"] as? String) ?? ""
            return .success((text.trimmingCharacters(in: .whitespacesAndNewlines), best?["Confidence"] as? Double))
        }
        if ["NoMatch", "InitialSilenceTimeout", "BabbleTimeout"].contains(status) { return .success(("", nil)) }
        return .failure(.badResponse)
    }

    private static func parseOpenAI(_ j: [String: Any]) -> Outcome {
        guard let text = j["text"] as? String else { return .failure(.badResponse) }
        return .success((text.trimmingCharacters(in: .whitespacesAndNewlines), nil))
    }

    /// 从错误响应里取一句简短的说明（最多 120 个字符）。
    private static func errorMessage(_ data: Data?) -> String {
        guard let data, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        let m = ((j["error"] as? [String: Any])?["message"] as? String) ?? (j["message"] as? String) ?? (j["error"] as? String) ?? ""
        return String(m.prefix(120))
    }
}
