import SwiftUI

// MARK: - 按键手感：调长按时长、连按间隔，并在遥控器上实测自己的按法
//
// 测试区只用 RemoteModel.pressLog（每一下的按下、松开时间），不碰按键的动作：测的时候按键照常执行它设好的动作。
// "按现在的设置会认作什么"在这里按同样的规则算一遍（和 main.swift 里 recognize 的规则一致），改了滑块立刻能看到结果变不变。

struct TimingPane: View {
    @ObservedObject var model: RemoteModel
    @AppStorage(PressTiming.longKey) private var long = PressTiming.defaultLong
    @AppStorage(PressTiming.gapKey) private var gap = PressTiming.defaultGap

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "按键手感", subtitle: "长按要按多久、连按两下最多隔多久 · 在遥控器上按几下就能量出你的习惯 · 自动保存")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    FormGroup {
                        sliderRow("连按间隔", value: $gap, range: PressTiming.gapRange, fallback: PressTiming.defaultGap,
                                  detail: "松开后这么久之内又按下，算同一组连按。设长了慢慢按也认得出，但设了连按的键，单按要多等这么久才执行。")
                        Hairline()
                        sliderRow("长按时长", value: $long, range: PressTiming.longRange, fallback: PressTiming.defaultLong,
                                  detail: "按住超过这么久算长按。设短了，点一下按得慢会被当成长按。")
                    }
                    HStack {
                        Spacer()
                        Button("恢复默认") { gap = PressTiming.defaultGap; long = PressTiming.defaultLong }
                            .buttonStyle(.pillSmall)
                            .disabled(gap == PressTiming.defaultGap && long == PressTiming.defaultLong)
                    }
                    .padding(.top, 8)

                    GroupTitle(text: "测一测", top: 14, bottom: 7)
                    PressTester(model: model, gap: $gap, long: long)
                }
                .padding(.top, 14).padding(.leading, 20).padding(.trailing, 26).padding(.bottom, 20)
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, fallback: Double, detail: String) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail).font(Theme.ui(12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            // 滑块粗调，旁边的上下箭头按 0.01 秒细调。
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = (($0 * 100).rounded() / 100) }), in: range)
                .frame(width: 220)
            Stepper("", value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = (($0 * 100).rounded() / 100) }),
                    in: range, step: 0.01)
                .labelsHidden()
            Text(String(format: "%.2f 秒", value.wrappedValue))
                .font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit()
                .frame(width: 62, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }
}

/// 测试区：最近一串按键的时间线、按现在的设置会认作什么、多次测下来的统计和建议值。
struct PressTester: View {
    @ObservedObject var model: RemoteModel
    @Binding var gap: Double
    let long: Double

    typealias Stamp = RemoteModel.PressStamp

    /// 同一个键前后两下隔得比这还久，就不当成"想连按"，不画进同一条时间线、也不算进统计。
    static let window = 1.5

    var body: some View {
        let run = Self.lastRun(model.pressLog)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "hand.tap").foregroundStyle(Theme.accent)
                Text("在遥控器上连按同一个键两下，看两下之间隔了多久").font(Theme.ui(13, .medium))
                Spacer()
                Button("清空") { model.clearPressLog() }.buttonStyle(.pillSmall).disabled(model.pressLog.isEmpty)
            }
            .padding(.bottom, 4)
            Text("测的时候按键照常执行它设好的动作，挑一个不碍事的键（比如 OK 或方向键）。")
                .font(Theme.ui(12)).foregroundStyle(.secondary)

            if run.isEmpty {
                Text("还没有按键。按一下遥控器上的任意键开始。")
                    .font(Theme.ui(13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Timeline(run: run, gap: gap, long: long).padding(.top, 30)
                verdict(run).padding(.top, 14)
            }
            stats.padding(.top, 14)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.group))
    }

    // MARK: 结论

    @ViewBuilder private func verdict(_ run: [Stamp]) -> some View {
        let name = model.base.button(id: run[0].id)?.title ?? run[0].id
        let groups = Self.recognize(run, gap: gap, long: long, holdDetectable: model.base.button(id: run[0].id)?.holdDetectable ?? true)
        let gaps = Self.gaps(run)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("「\(name)」按了 \(run.count) 下").font(Theme.ui(13, .medium))
                if run.last?.up == nil { Text("· 正在按").foregroundStyle(Theme.amberInk) }
            }
            if !groups.isEmpty {
                HStack(spacing: 6) {
                    Text("按现在的设置，认作").foregroundStyle(.secondary)
                    ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
                        if i > 0 { Text("+").foregroundStyle(.secondary) }
                        Text(g).font(Theme.ui(13, .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Capsule().fill(groups.count == 1 ? Theme.accent.opacity(0.14) : Theme.amber.opacity(0.18)))
                    }
                }
                .font(Theme.ui(13))
            }
            if let worst = gaps.max(), worst > gap {
                Text(String(format: "有一下隔了 %.2f 秒，超过了连按间隔 %.2f 秒，所以被拆开了。想认成一组，就把连按间隔调到 %.2f 秒以上。",
                            worst, gap, Self.roundUp(worst + 0.02)))
                    .font(Theme.ui(12)).foregroundStyle(Theme.amberInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: 统计和建议

    @ViewBuilder private var stats: some View {
        let all = Self.allGaps(model.pressLog)
        if !all.isEmpty {
            let lo = all.min()!, hi = all.max()!, avg = all.reduce(0, +) / Double(all.count)
            // 按九成的连按都连得上来建议（再留两成余量），不按最慢的那次：最慢的往往是隔了一会儿才按的下一组，不是想连按。
            let p90 = all.sorted()[min(all.count - 1, Int((Double(all.count) * 0.9).rounded(.up)) - 1)]
            let suggest = min(PressTiming.gapRange.upperBound, max(PressTiming.gapRange.lowerBound, Self.roundUp(p90 * 1.2)))
            VStack(alignment: .leading, spacing: 8) {
                Hairline(leading: 0)
                Text("最近 \(all.count) 次两下之间").font(Theme.ui(12.5, .medium)).foregroundStyle(.secondary).padding(.top, 6)
                // 每次的间隔：没超过连按间隔是绿色，超过了是橙色
                FlowChips(values: Array(all.suffix(16)), limit: gap)
                Text(String(format: "最快 %.2f 秒 · 最慢 %.2f 秒 · 平均 %.2f 秒", lo, hi, avg)).font(Theme.ui(12.5))
                HStack(spacing: 10) {
                    if all.count < 4 {
                        Text("再连按几次（至少 4 次），就能给出建议的连按间隔。").font(Theme.ui(12.5)).foregroundStyle(.secondary)
                    } else if abs(suggest - gap) >= 0.015 {
                        Text(String(format: "让你九成的连按都能连上、再留点余量，建议连按间隔 %.2f 秒。", suggest)).font(Theme.ui(12.5))
                        Button(String(format: "设成 %.2f 秒", suggest)) { gap = suggest }.buttonStyle(.pillSmall)
                    } else {
                        Label("现在的连按间隔正合适。", systemImage: "checkmark.circle.fill").font(Theme.ui(12.5)).foregroundStyle(Theme.green)
                    }
                }
                if let hold = Self.maxShortHold(model.pressLog, long: long), hold > long * 0.75 {
                    Text(String(format: "你点一下最久按住了 %.2f 秒，离长按的 %.2f 秒很近，按得慢时可能被当成长按。", hold, long))
                        .font(Theme.ui(12)).foregroundStyle(Theme.amberInk).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: 计算

    /// 最后按的那个键最近的一串：同一个键、前后两下隔不到 window 秒，最多 9 下。中间按了别的键就断开。
    static func lastRun(_ log: [Stamp]) -> [Stamp] {
        guard let last = log.last else { return [] }
        var run = [last]
        for p in log.dropLast().reversed() {
            guard p.id == last.id, let up = p.up, run[0].down - up <= window, run.count < 9 else { break }
            run.insert(p, at: 0)
        }
        return run
    }

    /// 每两下之间：上一下松开到下一下按下（识别连按用的就是这段）。
    static func gaps(_ run: [Stamp]) -> [Double] {
        zip(run, run.dropFirst()).compactMap { a, b in a.up.map { max(0, b.down - $0) } }
    }

    /// 全部记录里，同一个键连着按、隔不到 window 秒的每一次间隔（按时间顺序）。
    static func allGaps(_ log: [Stamp]) -> [Double] {
        zip(log, log.dropFirst()).compactMap { a, b in
            guard a.id == b.id, let up = a.up else { return nil }
            let g = b.down - up
            return g >= 0 && g <= window ? g : nil
        }
    }

    /// 不是长按的那些按键里，按住最久的一次。
    static func maxShortHold(_ log: [Stamp], long: Double) -> Double? {
        log.compactMap { s in s.up.map { $0 - s.down } }.filter { $0 < long }.max()
    }

    /// 按和 main.swift 里 recognize 一样的规则，把这一串分组：每组是"短按""长按"或"连按 N 次"。
    static func recognize(_ run: [Stamp], gap: Double, long: Double, holdDetectable: Bool) -> [String] {
        var result: [String] = []
        var count = 0
        func close() {
            if count == 1 { result.append("短按") } else if count > 1 { result.append("连按 \(count) 次") }
            count = 0
        }
        for (i, s) in run.enumerated() {
            if i > 0, let up = run[i - 1].up, s.down - up > gap { close() }
            count += 1
            let held = (s.up ?? CFAbsoluteTimeGetCurrent()) - s.down
            if count == 1, holdDetectable, held >= long {
                result.append("长按"); count = 0
            }
        }
        if run.last?.up != nil { close() }
        return result
    }

    /// 向上取到 0.01 秒。
    static func roundUp(_ v: Double) -> Double { (v * 100).rounded(.up) / 100 }
}

/// 时间线：蓝块是按住的时间（够长按的变橙），每次松开后浅绿的一段是"连按间隔"的窗口——下一下落在窗口里就算同一组。
private struct Timeline: View {
    let run: [RemoteModel.PressStamp]
    let gap: Double
    let long: Double

    var body: some View {
        // 正在按的时候按块要跟着变长，用动画时钟；松开后不再刷新。
        TimelineView(.animation(minimumInterval: 1 / 30, paused: run.last?.up != nil)) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            let t0 = run[0].down
            let end = max((run.last?.up ?? now) + gap, t0 + 0.6)
            GeometryReader { geo in
                let w = geo.size.width
                let x = { (t: Double) in CGFloat((t - t0) / (end - t0)) * w }
                ZStack(alignment: .topLeading) {
                    // 刻度：每 0.5 秒一格
                    ForEach(Array(stride(from: 0.0, through: end - t0, by: 0.5)), id: \.self) { s in
                        Rectangle().fill(Theme.separator).frame(width: 1, height: 52).offset(x: x(t0 + s), y: 0)
                        Text(String(format: s == 0 ? "0" : "%.1f 秒", s)).font(Theme.ui(10)).foregroundStyle(Theme.text3)
                            .fixedSize().offset(x: x(t0 + s) + 3, y: 56)
                    }
                    ForEach(Array(run.enumerated()), id: \.offset) { i, s in
                        let up = s.up ?? now
                        if let u = s.up {
                            // 连按窗口：中间的画到下一下按下为止（落在窗口里就是同一组），最后一下画完整，表示还在等下一下
                            let stop = i + 1 < run.count ? min(u + gap, run[i + 1].down) : u + gap
                            RoundedRectangle(cornerRadius: 3).fill(Theme.green.opacity(0.22))
                                .frame(width: max(2, x(stop) - x(u)), height: 8).offset(x: x(u), y: 30)
                        }
                        let isLong = up - s.down >= long
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(isLong ? Theme.amber : Theme.accent)
                            .frame(width: max(6, x(up) - x(s.down)), height: 26).offset(x: x(s.down), y: 4)
                            .overlay(alignment: .topLeading) {
                                Text("\(i + 1)").font(Theme.ui(11, .semibold)).foregroundStyle(.white)
                                    .fixedSize().offset(x: x(s.down) + 5, y: 9)
                                    .opacity(x(up) - x(s.down) > 14 ? 1 : 0)
                            }
                        if i > 0, let prevUp = run[i - 1].up {
                            let g = s.down - prevUp
                            let ok = g <= gap
                            Text(String(format: "%.2f 秒", g))
                                .font(Theme.ui(11.5, .semibold)).monospacedDigit()
                                .foregroundStyle(ok ? Theme.green : Theme.amberInk)
                                .fixedSize()
                                .position(x: (x(prevUp) + x(s.down)) / 2, y: -10)
                        }
                    }
                }
            }
            .frame(height: 70)
        }
    }
}

/// 一排小标签，每个是一次两下之间的间隔。
private struct FlowChips: View {
    let values: [Double]
    let limit: Double
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                Text(String(format: "%.2f", v)).font(Theme.ui(11.5, .medium)).monospacedDigit()
                    .foregroundStyle(v <= limit ? Theme.green : Theme.amberInk)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill((v <= limit ? Theme.green : Theme.amber).opacity(0.12)))
            }
        }
    }
}
