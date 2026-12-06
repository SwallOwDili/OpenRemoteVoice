import SwiftUI
import AppKit

// MARK: - 关于页：应用信息、软件更新、使用与授权，三块各自分开。

struct AboutPane: View {
    @ObservedObject private var updates = UpdateChecker.shared
    @ObservedObject private var installer = UpdateInstaller.shared
    private static let repo = URL(string: "https://github.com/SwallOwDili/OpenRemoteVoice")!

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "关于")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    GroupTitle(text: "软件更新", top: 18, bottom: 7)
                    updateGroup
                    GroupTitle(text: "使用与授权", top: 18, bottom: 7)
                    licenseGroup
                }
                .padding(.top, 14).padding(.leading, 20).padding(.trailing, 26).padding(.bottom, 20)
            }
        }
    }

    /// 图标、名字、一句话介绍、版本号和几个常用链接。
    private var hero: some View {
        FormGroup {
            VStack(spacing: 8) {
                Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage)
                    .resizable().frame(width: 72, height: 72)
                Text("OpenRemoteVoice").font(Theme.ui(20, .semibold))
                Text("拿起遥控器，Vibe Talking。").font(Theme.ui(13, .medium))
                Text("说话就是打字，按键就是快捷键。").font(Theme.ui(12.5)).foregroundStyle(.secondary)
                Text("版本 \(UpdateNotice.installedVersion)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.text3)
                HStack(spacing: 18) {
                    Link("项目主页", destination: Self.repo)
                    Link("使用指南", destination: Self.repo.appendingPathComponent("blob/main/docs/使用指南.md"))
                    Link("反馈问题", destination: Self.repo.appendingPathComponent("issues"))
                }
                .font(Theme.ui(12.5)).padding(.top, 4)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 22)
        }
    }

    private var updateGroup: some View {
        FormGroup {
            ToggleRow(title: "自动检查更新", detail: "每天检查一次 GitHub Release，只查询公开的版本信息，不上传任何按键或语音。",
                      isOn: $updates.automatic)
            Hairline()
            ToggleRow(title: "包含预发布版本", detail: "默认只发现正式版。开启后也会发现 rc 等预发布版本，它们可能不稳定。",
                      isOn: $updates.includePrerelease)
            Hairline()
            HStack(spacing: 10) {
                Text(updates.message).font(Theme.ui(12.5))
                    .foregroundStyle(updates.available == nil ? Color.secondary : Theme.accent)
                Spacer()
                if let release = updates.available {
                    Button("跳过此版本") { updates.skip() }.buttonStyle(.pill).disabled(installer.busy)
                    Button("查看新版 \(release.version)…") { AppDelegate.shared?.showUpdateDetails() }
                        .buttonStyle(.pillPrimary).disabled(installer.busy)
                } else {
                    Button(updates.checking ? "正在检查…" : "检查更新") { updates.check() }.buttonStyle(.pill).disabled(updates.checking)
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 48)
            if installer.phase != .idle || !installer.message.isEmpty {
                Hairline()
                VStack(alignment: .leading, spacing: 8) {
                    Text(installer.message).font(Theme.ui(12)).foregroundStyle(installer.phase == .idle ? Theme.red : Color.secondary)
                    if case .downloading(let fraction) = installer.phase { ProgressView(value: fraction) }
                    HStack(spacing: 8) {
                        if installer.phase == .ready {
                            Button("重启并安装") { AppDelegate.shared?.promptInstallReady() }.buttonStyle(.pillPrimary)
                        }
                        if installer.busy || installer.phase == .ready {
                            Button("取消更新") { installer.cancel() }.buttonStyle(.pill).disabled(installer.phase == .installing)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 12)
            }
        }
    }

    /// 署名、版权和许可证入口：NOTICE 第 7(b) 条要求对外发行的版本保留这些。
    private var licenseGroup: some View {
        FormGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text("个人及公司使用均免费").font(Theme.ui(13, .medium))
                Text("基于 OpenRemoteVoice · Copyright © 2026 SwallOwDili").font(Theme.ui(12))
                Link(Self.repo.absoluteString, destination: Self.repo).font(Theme.ui(12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 12)
            Hairline()
            VStack(alignment: .leading, spacing: 8) {
                NoteLine(symbol: "info.circle", text: "私人修改和内部使用无需公开源码。对外发行（含售卖）须提供对应源码，保留界面署名、版权与许可证，不得缩小接收者权利。闭源发行或移除规定的项目声明，须另行获取付费书面授权；不免除第三方义务。本软件不提供担保。")
                HStack(spacing: 14) {
                    Menu("许可证") {
                        Button("中文参考译文") { Self.openResource("LICENSE.zh-CN", "txt") }
                        Button("English · GPL v3 原文") { Self.openResource("LICENSE", nil) }
                    }
                    Menu("署名条款") {
                        Button("中文") { Self.openResource("NOTICE.zh-CN", "txt") }
                        Button("English") { Self.openResource("NOTICE", nil) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                NoteLine(symbol: "globe", text: "中文译文供理解使用，法律条款以英文原文为准。")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    /// 打开 App 里自带的许可文件（用系统默认的文本查看器）。
    private static func openResource(_ name: String, _ ext: String?) {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) { NSWorkspace.shared.open(url) }
    }
}
