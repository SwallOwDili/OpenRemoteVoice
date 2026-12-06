// 配对工具：连接指定名字的低功耗蓝牙设备，列出它的服务和特征，尝试读取（会触发系统配对）。
// 用法: bt_pair [设备名，默认 alibaba] [保持连接秒数，默认 30] [plain]
// 名字匹配，或广播里带 1812（键盘/遥控类）服务的设备，都会被当作目标。
import CoreBluetooth
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
let targetName = args.first(where: { Double($0) == nil && $0 != "plain" }) ?? "alibaba"
let hold = Double(args.first(where: { Double($0) != nil }) ?? "") ?? 30
let t0 = CFAbsoluteTimeGetCurrent()
func el() -> Double { CFAbsoluteTimeGetCurrent() - t0 }
func log(_ s: String) { print(String(format: "[%5.1fs] %@", el(), s)); fflush(stdout) }
func hex(_ d: Data?) -> String { guard let d else { return "(空)" }; return d.map { String(format: "%02X", $0) }.joined(separator: " ") }

let known: [String: String] = ["1800": "通用访问", "1801": "通用属性", "180A": "设备信息", "180F": "电池", "1812": "键盘/遥控(HID)",
                               "2A19": "电量", "2A29": "厂商名", "2A24": "型号", "2A26": "固件版本", "2A50": "PnP ID", "2A00": "设备名",
                               "2A4A": "HID 信息", "2A4B": "HID 报告描述", "2A4D": "HID 报告", "2A4E": "HID 协议模式"]

// 系统的配对代理（非公开接口）。用它是为了在配对时带上"不做跨传输密钥派生"选项：
// 这支遥控器是蓝牙 4.0 的老固件，默认的配对请求会被它以"参数无效"拒绝。
@objc protocol PairingAgentProto {
    func setDelegate(_ d: AnyObject?)
    func pairPeer(_ peer: CBPeer, options: NSDictionary?)
    func respondToPairingRequest(_ peer: CBPeer, type: Int, accept: Bool, data: NSDictionary?)
    func isPeerPaired(_ peer: CBPeer) -> Bool
}
let plainPairing = CommandLine.arguments.contains("plain")   // 加 plain 表示不带任何选项，走系统默认配对

final class Pairer: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    var central: CBCentralManager!
    var target: CBPeripheral?
    var connectedAt = 0.0
    var done = false
    var adverts = 0
    var others = Set<UUID>()
    var agent: PairingAgentProto?
    var paired = false
    var pendingReads: [CBCharacteristic] = []

    func startPairing(_ p: CBPeripheral) {
        guard let raw = central.perform(Selector(("sharedPairingAgent")))?.takeUnretainedValue() else { log("拿不到系统配对代理"); return }
        let a = unsafeBitCast(raw, to: PairingAgentProto.self)
        agent = a
        a.setDelegate(self)
        let opts: NSDictionary? = plainPairing ? nil : ["kCBMsgArgPairingOptionsDisableCTKD": true]
        log("发起配对，选项: \(opts ?? [:])")
        a.pairPeer(p, options: opts)
    }
    @objc(pairingAgent:peerDidCompletePairing:) func pairingDone(_ a: AnyObject, _ peer: CBPeer) {
        paired = true
        log("★★ 配对成功")
        if let p = target { for ch in pendingReads { if ch.properties.contains(.read) { p.readValue(for: ch) }; if ch.properties.contains(.notify) { p.setNotifyValue(true, for: ch) } } }
        pendingReads = []
    }
    @objc(pairingAgent:peerDidFailToCompletePairing:error:) func pairingFailed(_ a: AnyObject, _ peer: CBPeer, _ error: NSError?) {
        log("配对失败: \(error?.localizedDescription ?? "未知") (\(error?.code ?? 0))")
    }
    @objc(pairingAgent:peerDidRequestPairing:type:passkey:) func pairingRequested(_ a: AnyObject, _ peer: CBPeer, _ type: Int, _ passkey: AnyObject?) {
        log("对方请求确认配对，类型 \(type)，自动接受")
        agent?.respondToPairingRequest(peer, type: type, accept: true, data: nil)
    }
    @objc(pairingAgent:peerDidUnpair:) func unpaired(_ a: AnyObject, _ peer: CBPeer) { log("对方已取消配对") }
    var lastReport = 0.0
    var connected = false
    func tick() {
        guard target != nil, !connected, el() - lastReport >= 5 else { return }
        log("还没连上；过去 5 秒收到它的广播 \(adverts) 次")
        adverts = 0; lastReport = el()
    }

    func start() { central = CBCentralManager(delegate: self, queue: .main) }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        guard c.state == .poweredOn else { log("蓝牙状态不可用: \(c.state.rawValue)"); return }
        // 已经被系统连上的 HID 设备不会再广播，先查一下
        let already = c.retrieveConnectedPeripherals(withServices: [CBUUID(string: "1812")])
        if let p = already.first(where: { ($0.name ?? "") == targetName }) {
            log("系统已经连着 \(targetName)，直接复用这条连接")
            target = p; p.delegate = self; c.connect(p, options: nil); return
        }
        log("开始找名字是 \(targetName) 的设备")
        c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        let hid = ((ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []).contains(CBUUID(string: "1812"))
        // 名字对得上，或者广播里声明自己是键盘/遥控类设备，都算目标（配对状态下名字可能会变）
        guard name == targetName || hid || p.identifier == target?.identifier else {
            if others.insert(p.identifier).inserted, rssi.intValue > -65, rssi.intValue != 127 { log("附近另有设备: \(name.isEmpty ? "(无名字)" : name)  信号 \(rssi) dBm") }
            return
        }
        adverts += 1
        guard target == nil else { return }
        log("找到 \(name)，信号 \(rssi) dBm，发起连接（会一直等，直到它接受）")
        target = p; p.delegate = self; lastReport = el()
        c.connect(p, options: nil)   // 不停扫描，用来统计广播频率
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connectedAt = el(); connected = true
        c.stopScan()
        log("★ 已连接，先配对，再读取服务列表")
        startPairing(p)
        p.discoverServices(nil)
    }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        log("连接失败: \(error?.localizedDescription ?? "未知")"); done = true
    }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        log(String(format: "连接断开（连上 %.1f 秒后）: %@", el() - connectedAt, error?.localizedDescription ?? "正常断开"))
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { log("读取服务失败: \(error.localizedDescription)"); return }
        let list = p.services ?? []
        log("服务 \(list.count) 个: " + list.map { s in "\(s.uuid.uuidString)\(known[s.uuid.uuidString].map { "(\($0))" } ?? "")" }.joined(separator: ", "))
        for s in list { p.discoverCharacteristics(nil, for: s) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        if let error { log("读取 \(s.uuid.uuidString) 的特征失败: \(error.localizedDescription)"); return }
        for ch in s.characteristics ?? [] {
            var props: [String] = []
            if ch.properties.contains(.read) { props.append("可读") }
            if ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse) { props.append("可写") }
            if ch.properties.contains(.notify) { props.append("可通知") }
            log("  \(s.uuid.uuidString) / \(ch.uuid.uuidString)\(known[ch.uuid.uuidString].map { "(\($0))" } ?? "")  \(props.joined(separator: "·"))")
            // 没配对前不碰数据：读加密数据会触发系统默认配对，那正是被遥控器拒绝的那种
            if !paired { pendingReads.append(ch); continue }
            if ch.properties.contains(.read) { p.readValue(for: ch) }
            if ch.properties.contains(.notify) { p.setNotifyValue(true, for: ch) }
        }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        let label = "\(ch.uuid.uuidString)\(known[ch.uuid.uuidString].map { "(\($0))" } ?? "")"
        if let error { log("  读 \(label) 失败: \(error.localizedDescription)"); return }
        var text = ""
        if let v = ch.value, let s = String(data: v, encoding: .utf8), s.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }), !s.isEmpty { text = "  \"\(s)\"" }
        log("  数据 \(label): \(hex(ch.value))\(text)")
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if let error { log("  订阅 \(ch.uuid.uuidString) 失败: \(error.localizedDescription)") }
        else { log("  已订阅 \(ch.uuid.uuidString)") }
    }
}

let pr = Pairer()
pr.start()
let end = CFAbsoluteTimeGetCurrent() + hold
while CFAbsoluteTimeGetCurrent() < end, !pr.done {
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    pr.tick()
    if pr.connected, el() - pr.connectedAt > 25 { break }   // 连上后再留 25 秒读数据
}
if pr.target == nil { log("在 \(Int(hold)) 秒内没有找到 \(targetName)") }
log("结束（不主动断开，由系统决定是否保持连接）")
