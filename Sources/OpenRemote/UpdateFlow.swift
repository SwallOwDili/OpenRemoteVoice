import AppKit

/// 软件更新的菜单项和对话框，流程：检查 GitHub Release → 看新版说明 → 下载并校验（SHA-256 + 与当前版本同一签名）
/// → 确认后退出、替换、重新打开 → 下次启动告诉用户结果。签名不变，所以输入监控、辅助功能等授权都不用重新设置。
extension AppDelegate {
    /// 菜单栏里的「检查更新…」，有新版时变成「发现新版 x.y.z…」。
    func addUpdateMenuItem(to menu: NSMenu) {
        let item = NSMenuItem(title: UpdateChecker.shared.menuTitle, action: #selector(checkUpdatesFromMenu), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        updateMenuItem = item
        UpdateChecker.shared.onChange = { [weak self] in self?.updateMenuItem?.title = UpdateChecker.shared.menuTitle }
    }

    /// 启动后：按设置每天检查一次，清理上次异常退出留下的临时目录，再说说上一次更新的结果。
    func startUpdates() {
        UpdateChecker.shared.start()
        UpdateInstaller.shared.sweepStaleStaging()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showUpdateResultIfNeeded() }
    }

    private func showAbout() { settingsWindow.show(tab: .about) }

    @objc func checkUpdatesFromMenu() {
        guard !updateAlertShowing else { return }
        if UpdateChecker.shared.available != nil { showUpdateDetails(); return }
        showAbout()
        UpdateChecker.shared.check()
    }

    func showUpdateDetails() {
        guard !updateAlertShowing, let release = UpdateChecker.shared.available, let url = release.pageURL else { return }
        showAbout()
        let installer = UpdateInstaller.shared
        let blocked = installer.blockingReason()
        let alert = NSAlert()
        alert.messageText = "OpenRemoteVoice \(release.version) 已发布"
        alert.informativeText = blocked == nil
            ? "选择“下载并更新”后，应用会下载并校验新版，确认后才会重启安装；按键设置保留，输入监控和辅助功能授权不变。"
            : "\(blocked?.localizedDescription ?? "")。"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 430, height: 260)); scroll.hasVerticalScroller = true
        let notes = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        notes.autoresizingMask = [.width]
        notes.isEditable = false
        notes.textContainerInset = NSSize(width: 4, height: 6)
        scroll.documentView = notes
        // 图片先占位，后台加载；关掉对话框就取消没加载完的。
        let imageWidth = scroll.contentSize.width - 2 * notes.textContainerInset.width - 2 * (notes.textContainer?.lineFragmentPadding ?? 5)
        notes.textStorage?.setAttributedString(ReleaseNotes.attributed(String((release.body ?? "").prefix(12000)), imageWidth: imageWidth))
        let images = ReleaseNoteImageLoader()
        if let storage = notes.textStorage { images.load(into: storage, width: imageWidth) }
        alert.accessoryView = scroll
        alert.addButton(withTitle: blocked == nil ? "下载并更新" : "前往下载")
        alert.addButton(withTitle: "稍后")
        alert.addButton(withTitle: "跳过此版本")
        presentUpdateAlert(alert) { [weak self] response in
            images.cancel()
            if response == .alertFirstButtonReturn {
                if blocked == nil {
                    installer.onReady = { [weak self] in self?.promptInstallReady() }
                    installer.prepare(release)
                } else { NSWorkspace.shared.open(url) }
            } else if response == .alertThirdButtonReturn { UpdateChecker.shared.skip() }
        }
    }

    func promptInstallReady() {
        let installer = UpdateInstaller.shared
        guard installer.phase == .ready, let release = installer.preparedRelease, !updateAlertShowing else { return }
        showAbout()
        let alert = NSAlert()
        alert.messageText = "OpenRemoteVoice \(release.version) 已准备好"
        alert.informativeText = "新版已下载，SHA-256 与签名均已验证。现在重启并安装？重启后会自动重新打开，按键设置保留。"
        alert.addButton(withTitle: "重启并安装")
        alert.addButton(withTitle: "稍后")
        presentUpdateAlert(alert) { response in
            guard response == .alertFirstButtonReturn else { return }
            if installer.installAndRelaunch() {
                Log.write("开始安装新版 \(release.version)，退出等待替换")
                NSApp.terminate(nil)
            }
        }
    }

    func showUpdateResultIfNeeded() {
        guard let notice = UpdateNotice.consumePending(), !updateAlertShowing else { return }
        Log.write(notice.succeeded ? "已更新到 \(notice.to)（原 \(notice.from)）" : "更新到 \(notice.to) 没有完成，仍是 \(notice.from)")
        showAbout()
        let alert = NSAlert()
        if notice.succeeded {
            alert.messageText = "OpenRemoteVoice 已更新到 \(notice.to)"
            alert.informativeText = "上一个版本是 \(notice.from)。按键设置和授权保持不变。"
        } else {
            alert.messageText = "更新未完成"
            alert.informativeText = "仍在使用 \(notice.from)，已保留当前版本。可以在「设置 → 关于」重新尝试，或前往 GitHub 手动下载。"
        }
        alert.addButton(withTitle: "好")
        presentUpdateAlert(alert) { _ in }
    }

    /// 对话框挂在设置窗口上（上面几处都会先打开设置的「关于」）。
    private func presentUpdateAlert(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let parent = settingsWindow.window else { completion(alert.runModal()); return }
        updateAlertShowing = true
        alert.beginSheetModal(for: parent) { [weak self] response in
            self?.updateAlertShowing = false
            completion(response)
        }
    }
}
