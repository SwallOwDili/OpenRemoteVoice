// 扫描工具：扫描附近的蓝牙设备（低功耗广播 + 经典蓝牙查询），只看、不连接、不配对。
// 用法: bt_scan [秒，默认 40] [near]
//   前 8 秒是"基线"（先不要碰遥控器），之后出现的新设备会标 ★新出现。
//   加 near 只显示信号强于 -65 dBm 的设备（遥控器贴着电脑时用）。
import CoreBluetooth
import Foundation
import IOBluetooth

let args = Array(CommandLine.arguments.dropFirst())
let seconds = Double(args.first(where: { Double($0) != nil }) ?? "") ?? 40
let nearOnly = args.contains("near")
let baseline = 8.0
let t0 = CFAbsoluteTimeGetCurrent()
func el() -> Double { CFAbsoluteTimeGetCurrent() - t0 }
func log(_ s: String) { print(String(format: "[%5.1fs] %@", el(), s)); fflush(stdout) }

struct Seen { var name: String; var first: Double; var count: Int; var maxRSSI: Int; var info: String; var isNew: Bool }

final class Scanner: NSObject, CBCentralManagerDelegate, IOBluetoothDeviceInquiryDelegate {
    var central: CBCentralManager!
    var seen: [UUID: Seen] = [:]
    var classic: [String: String] = [:]
    var inquiry: IOBluetoothDeviceInquiry?

    func start() {
        central = CBCentralManager(delegate: self, queue: .main)
        if let inq = IOBluetoothDeviceInquiry(delegate: self) {
            inq.inquiryLength = 10
            inq.updateNewDeviceNames = true
            inquiry = inq
            let r = inq.start()
            log("经典蓝牙查询启动: \(r == kIOReturnSuccess ? "成功" : "失败 \(r)")")
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        let names: [CBManagerState: String] = [.poweredOn: "已开启", .poweredOff: "蓝牙已关闭", .unauthorized: "没有蓝牙权限", .unsupported: "不支持", .resetting: "重置中", .unknown: "未知"]
        log("低功耗蓝牙状态: \(names[c.state] ?? "?")")
        if c.state == .poweredOn {
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            log("开始扫描。前 \(Int(baseline)) 秒是基线，请先不要碰遥控器。")
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        let r = rssi.intValue
        if r == 127 { return }
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? "(无名字)"
        var parts: [String] = []
        if let s = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID], !s.isEmpty {
            parts.append("服务 " + s.map { $0.uuidString == "1812" ? "1812(键盘/遥控类)" : $0.uuidString }.joined(separator: ","))
        }
        if let m = ad[CBAdvertisementDataManufacturerDataKey] as? Data, m.count >= 2 {
            parts.append(String(format: "厂商 0x%02X%02X +%d字节", m[1], m[0], m.count - 2))
        }
        if let conn = ad[CBAdvertisementDataIsConnectable] as? NSNumber { parts.append(conn.boolValue ? "可连接" : "不可连接") }
        let info = parts.joined(separator: "，")
        if var s = seen[p.identifier] {
            s.count += 1
            if r > s.maxRSSI { s.maxRSSI = r }
            if s.name == "(无名字)", name != "(无名字)" { s.name = name; if !nearOnly || r > -65 { log("  补到名字: \(name)") } }
            if s.info.isEmpty { s.info = info }
            seen[p.identifier] = s
        } else {
            let isNew = el() > baseline
            seen[p.identifier] = Seen(name: name, first: el(), count: 1, maxRSSI: r, info: info, isNew: isNew)
            if isNew, !nearOnly || r > -65 { log("★新出现  \(name)  信号 \(r) dBm  \(info)") }
        }
    }

    func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        let addr = device.addressString ?? "?"
        if classic[addr] == nil {
            classic[addr] = device.name ?? "(无名字)"
            log("经典蓝牙发现  \(classic[addr]!)  地址 \(addr)")
        }
    }
    func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) {
        if !aborted, el() < seconds - 12 { _ = sender.start() }   // 时间够就再查一轮
    }

    func summary() {
        print("\n=== 结果 ===")
        let all = seen.values.sorted { $0.maxRSSI > $1.maxRSSI }
        let shown = nearOnly ? all.filter { $0.maxRSSI > -65 } : all
        print("低功耗设备共 \(all.count) 个\(nearOnly ? "，其中信号强于 -65 dBm 的 \(shown.count) 个" : "")；基线之后才出现的 \(all.filter { $0.isNew }.count) 个")
        for s in shown.prefix(40) {
            print(String(format: "  %@ %@  最强 %d dBm  首次 %.1fs  收到 %d 次  %@", s.isNew ? "★" : " ", s.name, s.maxRSSI, s.first, s.count, s.info))
        }
        print("经典蓝牙设备 \(classic.count) 个")
        for (a, n) in classic { print("  \(n)  \(a)") }
        print("说明：低功耗扫描看不到设备的 MAC 地址（系统隐藏），只能靠名字、信号强弱、出现时机来认。")
    }
}

let sc = Scanner()
sc.start()
let end = CFAbsoluteTimeGetCurrent() + seconds
var announced = false
while CFAbsoluteTimeGetCurrent() < end {
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    if !announced, el() > baseline { announced = true; log("—— 基线结束。现在可以按遥控器了 ——") }
}
sc.central?.stopScan()
_ = sc.inquiry?.stop()
sc.summary()
