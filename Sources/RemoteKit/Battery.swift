import Foundation

/// 读遥控器电量。走 `system_profiler`（系统蓝牙设置里显示的同一个数），这样不需要蓝牙权限。
/// 代价是慢（一两秒）且不是实时的，所以只在连上时和每隔几分钟读一次。
public enum RemoteBattery {
    /// 返回 0~100；读不到返回 nil。在后台线程执行，主线程回调。
    public static func read(config: RemoteConfig, completion: @escaping (Int?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let level = readSync(config: config)
            DispatchQueue.main.async { completion(level) }
        }
    }

    static func readSync(config: RemoteConfig) -> Int? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        func hex(_ v: Any?) -> Int? {
            guard let s = v as? String else { return nil }
            return Int(s.replacingOccurrences(of: "0x", with: ""), radix: 16)
        }
        for section in sections {
            for group in ["device_connected", "device_not_connected"] {
                for entry in section[group] as? [[String: Any]] ?? [] {
                    for (_, props) in entry {
                        guard let d = props as? [String: Any], hex(d["device_vendorID"]) == config.vendorID,
                              hex(d["device_productID"]) == config.productID else { continue }
                        for (k, v) in d where k.hasPrefix("device_batteryLevel") {
                            if let s = v as? String, let n = Int(s.filter(\.isNumber)) { return n }
                        }
                    }
                }
            }
        }
        return nil
    }
}
