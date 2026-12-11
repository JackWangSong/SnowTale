import Cocoa
import SpriteKit

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 每块显示器一个雪景覆盖层；overlays[0] 为主屏（带菜单栏的那块）
    var overlays: [ScreenOverlay] = []
    /// 主屏场景：程序坞授权、手动动作等只需一份的逻辑以它为准
    var scene: SnowScene { overlays[0].scene }
    var scenes: [SnowScene] { overlays.map { $0.scene } }
    var statusItem: NSStatusItem!
    var statusIconView: RotatingSnowflakeView?
    var settingsPanel: SettingsPanel?
    var globalClickMonitor: Any?
    var localEventMonitor: Any?
    var statsTimer: Timer?
    var fullscreenTimer: Timer?
    var idleTimer: Timer?
    let auroraSaver = AuroraScreensaverController()
    /// 所有屏幕都因全屏/大窗口收起时，菜单栏与面板显示「全屏省电中」
    var hiddenForFullscreen: Bool { !overlays.isEmpty && overlays.allSatisfy { $0.hiddenForFullscreen } }
    var stopRequested = false
    var pauseGeneration = 0
    private var lastStatusClickT: TimeInterval = 0
    private var speedPreviewTimer: Timer?
    nonisolated static let loginLabel = "com.snowtale.desktop"

    // Dashboard controls
    private var statusBadgeLabel: NSTextField?
    private var statusDot: NSView?
    private var pausePill: PillButton?
    private var flakesStatChip: NSTextField?
    private var snowmenStatChip: NSTextField?
    private var tripsStatChip: NSTextField?

    private var winToggle: StripTogglePill?
    private var dockToggle: StripTogglePill?
    private var plowToggle: StripTogglePill?
    private var ballsToggle: StripTogglePill?

    private var snowfallSlider: FestiveSliderView?
    private var snowfallBadge: NSTextField?
    private var flakeSizeSlider: FestiveSliderView?
    private var flakeSizeBadge: NSTextField?
    private var windSlider: FestiveSliderView?
    private var windBadge: NSTextField?
    private var driftSlider: FestiveSliderView?
    private var driftBadge: NSTextField?

    private var garlandSwitch: ToggleSwitchView?
    private var presetPills: [PresetPill] = []
    private var twinkleSlider: FestiveSliderView?
    private var twinkleBadge: NSTextField?

    private var jinglePill: PillButton?
    private var santaPill: PillButton?
    private var deerIntervalPills: [PillButton] = []
    private let reindeerOptions: [Int] = [1, 5, 10, 30]
    private var treeSwitch: ToggleSwitchView?
    private var treePlacementPills: [PillButton] = []
    private var snowScreenPills: [PillButton] = []
    private var buddySwitch: ToggleSwitchView?
    private var buddyHeaderLabel: NSTextField?
    private var buddyChips: [BuddyStepperChip] = []
    private var dockDropSwitch: ToggleSwitchView?

    private var plowStylePills: [PresetPill] = []
    private var plowPreviewPill: PillButton?
    private var plowSpeedSlider: FestiveSliderView?
    private var plowSpeedBadge: NSTextField?
    private var sweepIntervalPills: [PillButton] = []
    private let sweepOptions: [Int] = [1, 3, 5, 10]
    private var fullscreenSwitch: ToggleSwitchView?

    private var axPill: PillButton?
    private var tipLabel: NSTextField?
    private var batteryPill: PillButton?
    private var loginPill: PillButton?
    private var saverIdlePill: PillButton?

    nonisolated var loginPlistURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        return dir.appendingPathComponent("\(AppDelegate.loginLabel).plist")
    }

    nonisolated func loginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: loginPlistURL.path)
    }

    nonisolated func setLogin(_ on: Bool) {
        let fm = FileManager.default
        let plist = loginPlistURL
        if on {
            try? fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
            var exe = Bundle.main.executablePath ?? ""
            if exe.hasPrefix("/Volumes/") {
                let sysAppExe = "/Applications/SnowTale.app/Contents/MacOS/WinterIsComing"
                let userAppExe = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/SnowTale.app/Contents/MacOS/WinterIsComing").path
                if fm.isExecutableFile(atPath: sysAppExe) { exe = sysAppExe }
                else if fm.isExecutableFile(atPath: userAppExe) { exe = userAppExe }
            }
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
            	<key>Label</key>
            	<string>\(AppDelegate.loginLabel)</string>
            	<key>ProgramArguments</key>
            	<array>
            		<string>\(xmlEscaped(exe))</string>
            	</array>
            	<key>RunAtLoad</key>
            	<true/>
            	<key>KeepAlive</key>
            	<false/>
            	<key>LimitLoadToSessionType</key>
            	<string>Aqua</string>
            </dict>
            </plist>
            """
            try? xml.write(to: plist, atomically: true, encoding: .utf8)
            launchctl(["enable", "gui/\(getuid())/\(AppDelegate.loginLabel)"])
            launchctl(["bootstrap", "gui/\(getuid())", plist.path])
        } else {
            launchctl(["disable", "gui/\(getuid())/\(AppDelegate.loginLabel)"])
            try? fm.removeItem(at: plist)
        }
    }

    nonisolated func xmlEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    nonisolated func launchctl(_ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit() } catch {}
    }

    private func targetFrameRate() -> Int {
        if Cfg.saveBattery { return 30 }
        let screenFPS = NSScreen.screens.first?.maximumFramesPerSecond ?? 60
        return max(60, screenFPS)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !NSScreen.screens.isEmpty else { return }
        rebuildOverlays()

        setupStatusItem()
        startFullscreenMonitor()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(self, selector: #selector(suspendRendering), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(self, selector: #selector(resumeRendering), name: name, object: nil)
        }
        ws.addObserver(self, selector: #selector(spaceChanged),
                       name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        ws.addObserver(self, selector: #selector(frontAppChanged),
                       name: NSWorkspace.didActivateApplicationNotification, object: nil)
        idleTimer = Timer.scheduledTimer(timeInterval: 5.0, target: self, selector: #selector(checkIdleScreensaver), userInfo: nil, repeats: true)
    }

    @objc func checkIdleScreensaver() {
        guard Cfg.screensaverIdleSeconds > 0, !auroraSaver.isActive else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle >= Double(Cfg.screensaverIdleSeconds) {
            closeSettings()
            auroraSaver.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        auroraSaver.stop()
        Stats.shared.flush()
    }

    // MARK: - 多显示器覆盖层

    /// 按「下雪屏幕」设置挑选要下雪的显示器；只有一块屏时始终是它
    func targetScreens() -> [NSScreen] {
        let all = NSScreen.screens
        guard all.count > 1 else { return all }
        switch Cfg.snowScreens {
        case 1: return Array(all.dropFirst())
        case 2: return all
        default: return [all[0]]
        }
    }

    /// 为选中的每块显示器创建（或在设置 / 显示器变化后重建）雪景覆盖层；伙伴只放在第一个覆盖层
    func rebuildOverlays() {
        overlays.forEach { $0.close() }
        overlays = targetScreens().enumerated().map { idx, screen in
            let o = ScreenOverlay(screen: screen, isPrimary: idx == 0, frameRate: targetFrameRate())
            o.isStopped = { [weak self] in self?.stopRequested ?? false }
            o.onVisibilityChange = { [weak self] in
                self?.refreshStatusTitle()
                if self?.settingsShown == true { self?.refreshSettingsView() }
            }
            o.scene.onDockStatusChange = { [weak self] in
                if self?.settingsShown == true { self?.refreshSettingsView() }
            }
            if stopRequested {
                o.scene.snowfallEnabled = false
                o.scene.isPaused = true
                o.view?.isPaused = true
                o.window.orderOut(nil)
            }
            return o
        }
    }

    @objc func spaceChanged() {
        overlays.forEach { $0.spaceChanged() }
        refreshStatusTitle()
    }

    @objc func suspendRendering() {
        overlays.forEach { $0.view?.isPaused = true }
    }

    @objc func resumeRendering() {
        guard !scene.isPaused, !stopRequested else { return }
        for o in overlays where !o.hiddenForFullscreen { o.view?.isPaused = false }
        refreshStatusTitle()
    }

    /// 切换前台应用时立即重算，不等轮询，尽快收起
    @objc func frontAppChanged() {
        overlays.forEach { $0.tick() }
    }

    /// 常驻轮询（0.25s）：每块屏独立判断全屏/大窗口并收起或淡入
    func startFullscreenMonitor() {
        fullscreenTimer?.invalidate()
        fullscreenTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.overlays.forEach { $0.tick() }
            }
        }
    }

    // MARK: - 菜单栏图标与设置面板

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: 26)
        if let btn = statusItem.button {
            btn.title = ""
            btn.target = self
            btn.action = #selector(statusClicked)
            btn.sendAction(on: [.leftMouseDown, .rightMouseDown])
            let icon = RotatingSnowflakeView(frame: btn.bounds)
            icon.autoresizingMask = [.width, .height]
            btn.addSubview(icon)
            statusIconView = icon
        }
        refreshStatusTitle()

        let content = buildSettingsView()
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize

        let p = SettingsPanel(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        p.contentView = content
        settingsPanel = p
        installDismissMonitors()
    }

    var settingsShown: Bool { settingsPanel?.isVisible == true }

    func isPointOverSettings(_ pt: NSPoint) -> Bool {
        guard let p = settingsPanel, p.isVisible else { return false }
        return p.frame.contains(pt)
    }

    @objc func statusClicked() {
        let now = CACurrentMediaTime()
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseDown
        let isDoubleClick = (event?.clickCount ?? 1) >= 2 || (now - lastStatusClickT) < max(0.48, NSEvent.doubleClickInterval)
        if isRightClick || isDoubleClick {
            lastStatusClickT = 0
            closeSettings()
            showStatusQuickMenu()
            return
        }
        lastStatusClickT = now
        if settingsShown { closeSettings() } else { openSettings() }
    }

    func showStatusQuickMenu() {
        let menu = NSMenu()
        let pauseItem = NSMenuItem(title: stopRequested ? "▶ 继续下雪" : "⏸ 暂停下雪", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 SnowTale", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let btn = self.statusItem.button else { return }
            self.statusItem.menu = menu
            btn.performClick(nil)
            self.statusItem.menu = nil
        }
    }

    func openSettings() {
        guard let p = settingsPanel, let button = statusItem.button, let bw = button.window else { return }
        refreshSettingsView()
        p.contentView?.layoutSubtreeIfNeeded()
        if let fit = p.contentView?.fittingSize {
            p.setContentSize(fit)
        }
        let b = bw.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = bw.screen ?? NSScreen.main
        let vis = screen?.visibleFrame ?? .zero
        let size = p.frame.size
        var x = b.midX - size.width / 2
        if vis.width > 0 { x = max(vis.minX + 6, min(x, vis.maxX - size.width - 6)) }
        var y = b.minY - 6 - size.height
        if vis.height > 0 { y = max(vis.minY + 6, y) }
        p.setFrameOrigin(NSPoint(x: round(x), y: round(y)))

        p.alphaValue = 1
        p.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.statusItem.button?.highlight(self.settingsShown)
        }
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStatsLabels()
            }
        }
    }

    func closeSettings() {
        statsTimer?.invalidate()
        statsTimer = nil
        statusItem.button?.highlight(false)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.statusItem.button?.highlight(self.settingsShown)
        }
        guard let p = settingsPanel, p.isVisible else { return }
        p.orderOut(nil)
    }

    func installDismissMonitors() {
        removeDismissMonitors()
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in
            guard let self = self, self.settingsShown else { return }
            self.closeSettings()
        }
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDown) { [weak self] event in
            if let self = self, self.settingsShown, let w = event.window, self.overlays.contains(where: { $0.window === w }) {
                self.closeSettings()
            }
            return event
        }
    }

    func removeDismissMonitors() {
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
        if let m = localEventMonitor { NSEvent.removeMonitor(m); localEventMonitor = nil }
    }

    // MARK: - 原创「暖夜圣诞」Bento 面板构建

    private func sliderRow(title: String, min: Double, max: Double, value: Double,
                           leftHint: String, rightHint: String,
                           symbol: String, colors: [NSColor], iconTint: NSColor,
                           centered: Bool = false, hasSnow: Bool = false,
                           onChange: @escaping (Double) -> Void) -> (NSView, FestiveSliderView, NSTextField) {
        let wrap = NSStackView()
        wrap.orientation = .vertical
        wrap.alignment = .leading
        wrap.spacing = 2.5
        wrap.translatesAutoresizingMaskIntoConstraints = false

        let top = NSStackView()
        top.orientation = .horizontal
        top.alignment = .centerY
        top.translatesAutoresizingMaskIntoConstraints = false
        let name = makeLabel(title, size: 11, weight: .semibold)
        let badge = makeLabel("", size: 9.5, weight: .semibold, color: colors.last ?? PanelTheme.accentGold)
        badge.alignment = .right
        badge.wantsLayer = true
        badge.layer?.backgroundColor = (colors.last ?? PanelTheme.accentGold).withAlphaComponent(0.18).cgColor
        badge.layer?.cornerRadius = 5
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        top.addArrangedSubview(name)
        top.addArrangedSubview(spacer)
        top.addArrangedSubview(badge)

        let slider = FestiveSliderView(min: min, max: max, value: value, symbol: symbol,
                                       colors: colors, iconTint: iconTint,
                                       centered: centered, hasSnowInTrack: hasSnow)
        slider.onChange = onChange

        let hints = NSStackView()
        hints.orientation = .horizontal
        hints.translatesAutoresizingMaskIntoConstraints = false
        let lh = makeLabel(leftHint, size: 8.5, color: PanelTheme.subText)
        let rh = makeLabel(rightHint, size: 8.5, color: PanelTheme.subText)
        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hints.addArrangedSubview(lh)
        hints.addArrangedSubview(hSpacer)
        hints.addArrangedSubview(rh)

        wrap.addArrangedSubview(top)
        wrap.addArrangedSubview(slider)
        wrap.addArrangedSubview(hints)
        NSLayoutConstraint.activate([
            top.widthAnchor.constraint(equalTo: wrap.widthAnchor),
            slider.widthAnchor.constraint(equalTo: wrap.widthAnchor),
            hints.widthAnchor.constraint(equalTo: wrap.widthAnchor),
        ])
        return (wrap, slider, badge)
    }

    private func inlineStatChip(icon: String) -> (CardView, NSTextField) {
        let chip = CardView(radius: 9, bg: NSColor(calibratedWhite: 1, alpha: 0.06),
                            border: PanelTheme.accentGold.withAlphaComponent(0.18))
        let ic = makeLabel(icon, size: 10)
        let num = makeLabel("0", size: 10, weight: .bold)
        let row = NSStackView(views: [ic, num])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        row.edgeInsets = NSEdgeInsets(top: 3, left: 6.5, bottom: 3, right: 7.5)
        row.translatesAutoresizingMaskIntoConstraints = false
        chip.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: chip.topAnchor),
            row.bottomAnchor.constraint(equalTo: chip.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: chip.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: chip.trailingAnchor),
        ])
        return (chip, num)
    }

    /// 创建一张卡片及其内部纵向排列容器（四周留白与现有卡片一致）
    private func makeCardStack(spacing: CGFloat) -> (CardView, NSStackView) {
        let card = CardView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.edgeInsets = NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return (card, stack)
    }

    func buildSettingsView() -> NSView {
        let outer = PanelBackdropView(frame: .zero)

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 24, left: 13, bottom: 11, right: 13)
        root.translatesAutoresizingMaskIntoConstraints = false
        outer.addSubview(root)
        NSLayoutConstraint.activate([
            outer.widthAnchor.constraint(equalToConstant: 538),
            root.topAnchor.constraint(equalTo: outer.topAnchor),
            root.bottomAnchor.constraint(equalTo: outer.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
        ])

        // 1. 顶部圣诞贺卡标题栏（标题 + 统计 + 暂停/继续 + 退出）
        let heroCard = CardView(radius: 12,
                                bg: NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.38, alpha: 0.88),
                                border: PanelTheme.accentGold.withAlphaComponent(0.42))
        let heroRow = NSStackView()
        heroRow.orientation = .horizontal
        heroRow.alignment = .centerY
        heroRow.spacing = 8
        heroRow.edgeInsets = NSEdgeInsets(top: 8.5, left: 11, bottom: 8.5, right: 10)
        heroRow.translatesAutoresizingMaskIntoConstraints = false
        heroCard.addSubview(heroRow)
        NSLayoutConstraint.activate([
            heroRow.topAnchor.constraint(equalTo: heroCard.topAnchor),
            heroRow.bottomAnchor.constraint(equalTo: heroCard.bottomAnchor),
            heroRow.leadingAnchor.constraint(equalTo: heroCard.leadingAnchor),
            heroRow.trailingAnchor.constraint(equalTo: heroCard.trailingAnchor),
        ])

        let titleTf = makeLabel("🎄 SnowTale", size: 15.5, weight: .bold)
        let sDot = NSView()
        sDot.wantsLayer = true
        sDot.layer?.cornerRadius = 3.5
        sDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([sDot.widthAnchor.constraint(equalToConstant: 7), sDot.heightAnchor.constraint(equalToConstant: 7)])
        statusDot = sDot
        let sLbl = makeLabel("正在飘雪", size: 10, weight: .medium, color: PanelTheme.subText)
        statusBadgeLabel = sLbl
        let statusLine = NSStackView(views: [sDot, sLbl])
        statusLine.orientation = .horizontal
        statusLine.alignment = .centerY
        statusLine.spacing = 5
        let titleCol = NSStackView(views: [titleTf, statusLine])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 1.5

        let (c1, n1) = inlineStatChip(icon: "❄️")
        let (c2, n2) = inlineStatChip(icon: "⛄")
        let (c3, n3) = inlineStatChip(icon: "🚜")
        flakesStatChip = n1; snowmenStatChip = n2; tripsStatChip = n3
        let chipRow = NSStackView(views: [c1, c2, c3])
        chipRow.orientation = .horizontal
        chipRow.spacing = 5

        let pauseBtn = PillButton(title: "⏸ 暂停", size: 11, weight: .semibold,
                                  textColor: .white,
                                  bg: PanelTheme.accentRed.withAlphaComponent(0.92),
                                  activeBg: PanelTheme.accentMint.withAlphaComponent(0.92),
                                  radius: 13, height: 26)
        pauseBtn.onTap = { [weak self] in self?.togglePause() }
        pausePill = pauseBtn

        let quitBtn = PillButton(title: "✖", size: 11, weight: .bold,
                                 bg: NSColor(calibratedWhite: 1, alpha: 0.09),
                                 radius: 13, height: 26)
        quitBtn.onTap = { [weak self] in self?.quitApp() }

        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        heroRow.addArrangedSubview(titleCol)
        heroRow.addArrangedSubview(chipRow)
        heroRow.addArrangedSubview(hSpacer)
        heroRow.addArrangedSubview(pauseBtn)
        heroRow.addArrangedSubview(quitBtn)
        root.addArrangedSubview(heroCard)
        heroCard.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -26).isActive = true

        // 2. 四列垂直对齐开关+动作条：每列上方是开关，正下方是对应动作
        let pairGrid = NSStackView()
        pairGrid.orientation = .horizontal
        pairGrid.distribution = .fillEqually
        pairGrid.spacing = 7

        func makePairColumn(_ toggle: StripTogglePill, _ actionBtn: ActionStripButton) -> NSStackView {
            let col = NSStackView(views: [toggle, actionBtn])
            col.orientation = .vertical
            col.alignment = .centerX
            col.spacing = 5
            toggle.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
            actionBtn.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
            return col
        }

        let wTog = StripTogglePill(icon: "🏠", title: "窗口积雪", accent: PanelTheme.accentCyan)
        wTog.onTap = { [weak self] in self?.toggleSnowOnWindows() }
        let wAct = ActionStripButton(icon: "💨", title: "摇落积雪", accent: PanelTheme.accentCyan)
        wAct.onTap = { [weak self] in self?.shakeItOffNow() }

        let dTog = StripTogglePill(icon: "🏔️", title: "Dock 积雪", accent: PanelTheme.accentRed)
        dTog.onTap = { [weak self] in self?.toggleSnowOnDock() }
        let dAct = ActionStripButton(icon: "🌨️", title: "暴雪爆发", accent: PanelTheme.accentRed)
        dAct.onTap = { [weak self] in self?.snowBurstNow() }

        let pTog = StripTogglePill(icon: "🚜", title: "自动铲雪", accent: PanelTheme.accentGold)
        pTog.onTap = { [weak self] in self?.toggleAutoClear() }
        let pAct = ActionStripButton(icon: "🚜", title: "立即铲雪", accent: PanelTheme.accentGold)
        pAct.onTap = { [weak self] in self?.sweepNow() }

        let bTog = StripTogglePill(icon: "⛄", title: "雪球雪人", accent: PanelTheme.accentMint)
        bTog.onTap = { [weak self] in self?.toggleSnowballs() }
        let bAct = ActionStripButton(icon: "⛄", title: "堆个雪人", accent: PanelTheme.accentMint)
        bAct.onTap = { [weak self] in self?.buildSnowmanNow() }

        winToggle = wTog; dockToggle = dTog; plowToggle = pTog; ballsToggle = bTog
        for col in [makePairColumn(wTog, wAct),
                    makePairColumn(dTog, dAct),
                    makePairColumn(pTog, pAct),
                    makePairColumn(bTog, bAct)] {
            pairGrid.addArrangedSubview(col)
        }
        root.addArrangedSubview(pairGrid)
        pairGrid.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -26).isActive = true

        // 3. 双栏主体（左 248pt：圣诞伙伴 + 顶部彩灯 + 显示与屏幕；右 253pt：天气微调 + 铲雪车）
        let columns = NSStackView()
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.spacing = 9
        columns.translatesAutoresizingMaskIntoConstraints = false

        // --- 左栏 (248pt) ---
        let leftCol = NSStackView()
        leftCol.orientation = .vertical
        leftCol.alignment = .leading
        leftCol.spacing = 8
        leftCol.translatesAutoresizingMaskIntoConstraints = false
        leftCol.widthAnchor.constraint(equalToConstant: 248).isActive = true

        // 3A. 圣诞伙伴与场景装饰卡片（驯鹿 + 圣诞老人驾车 + 圣诞树 + 6 位桌面宠伙伴）
        let partyCard = CardView()
        let partyStack = NSStackView()
        partyStack.orientation = .vertical
        partyStack.alignment = .leading
        partyStack.spacing = 6.0
        partyStack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        partyStack.translatesAutoresizingMaskIntoConstraints = false
        partyCard.addSubview(partyStack)
        NSLayoutConstraint.activate([
            partyStack.topAnchor.constraint(equalTo: partyCard.topAnchor),
            partyStack.bottomAnchor.constraint(equalTo: partyCard.bottomAnchor),
            partyStack.leadingAnchor.constraint(equalTo: partyCard.leadingAnchor),
            partyStack.trailingAnchor.constraint(equalTo: partyCard.trailingAnchor),
        ])
        let partyHeader = NSStackView()
        partyHeader.orientation = .horizontal
        partyHeader.alignment = .centerY
        let partyTag = makeLabel("🎅 圣诞伙伴与装饰", size: 11, weight: .bold, color: PanelTheme.accentGold)
        let santaAutoBtn = PillButton(title: "定时附带圣诞老人", size: 9.2, weight: .medium,
                                      activeBg: PanelTheme.accentRed.withAlphaComponent(0.38),
                                      showDot: true, radius: 8, height: 19)
        santaAutoBtn.onTap = { [weak self] in self?.toggleSantaWithReindeer() }
        santaPill = santaAutoBtn
        let phSp = NSView()
        phSp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        partyHeader.addArrangedSubview(partyTag)
        partyHeader.addArrangedSubview(phSp)
        partyHeader.addArrangedSubview(santaAutoBtn)
        partyStack.addArrangedSubview(partyHeader)
        partyHeader.widthAnchor.constraint(equalTo: partyStack.widthAnchor, constant: -20).isActive = true

        let deerTop = NSStackView()
        deerTop.orientation = .horizontal
        deerTop.spacing = 4.5
        deerTop.alignment = .centerY
        let summonSantaBtn = PillButton(title: "🎅 圣诞老人驾临", size: 10, weight: .semibold,
                                        bg: PanelTheme.accentRed.withAlphaComponent(0.85),
                                        radius: 10, height: 23)
        summonSantaBtn.onTap = { [weak self] in self?.summonSantaNow() }
        let flyBtn = PillButton(title: "🦌 放飞", size: 10, weight: .semibold,
                                bg: NSColor(calibratedWhite: 1, alpha: 0.10),
                                radius: 10, height: 23)
        flyBtn.onTap = { [weak self] in self?.flyNow() }
        let jingleBtn = PillButton(title: "🔔 铃", size: 10, weight: .medium,
                                   activeBg: PanelTheme.accentGold.withAlphaComponent(0.35),
                                   showDot: true, radius: 10, height: 23)
        jingleBtn.onTap = { [weak self] in self?.toggleJingle() }
        jinglePill = jingleBtn
        let dSpacer = NSView()
        dSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        deerTop.addArrangedSubview(summonSantaBtn)
        deerTop.addArrangedSubview(flyBtn)
        deerTop.addArrangedSubview(dSpacer)
        deerTop.addArrangedSubview(jingleBtn)
        partyStack.addArrangedSubview(deerTop)
        deerTop.widthAnchor.constraint(equalTo: partyStack.widthAnchor, constant: -20).isActive = true

        let intervalRow = NSStackView()
        intervalRow.orientation = .horizontal
        intervalRow.spacing = 4
        intervalRow.alignment = .centerY
        let intLbl = makeLabel("飞过间隔", size: 9.5, color: PanelTheme.subText)
        intLbl.setContentHuggingPriority(.required, for: .horizontal)
        intervalRow.addArrangedSubview(intLbl)
        let intPillsRow = NSStackView()
        intPillsRow.orientation = .horizontal
        intPillsRow.distribution = .fillEqually
        intPillsRow.spacing = 4
        deerIntervalPills.removeAll()
        for (idx, mins) in reindeerOptions.enumerated() {
            let p = PillButton(title: "\(mins)分", size: 9.5, weight: .medium,
                               bg: NSColor(calibratedWhite: 1, alpha: 0.05),
                               activeBg: PanelTheme.accentCyan.withAlphaComponent(0.42),
                               radius: 7, height: 19)
            p.onTap = { [weak self] in self?.selectReindeerInterval(idx) }
            intPillsRow.addArrangedSubview(p)
            deerIntervalPills.append(p)
        }
        intervalRow.addArrangedSubview(intPillsRow)
        partyStack.addArrangedSubview(intervalRow)
        intervalRow.widthAnchor.constraint(equalTo: partyStack.widthAnchor, constant: -20).isActive = true

        // 圣诞树开关 + 增加/逐一清除按钮 + 位置选项（Dock / 底部 / 全部）
        let treeTopRow = NSStackView()
        treeTopRow.orientation = .horizontal
        treeTopRow.alignment = .centerY
        treeTopRow.spacing = 4
        let treeLbl = makeLabel("🎄 圣诞树", size: 10.5, weight: .semibold)
        let addTreeBtn = PillButton(title: "+ 加树", size: 9, weight: .semibold,
                                    bg: PanelTheme.accentMint.withAlphaComponent(0.28),
                                    radius: 7, height: 19)
        addTreeBtn.onTap = { [weak self] in self?.addTreeNow() }
        let clearTreeBtn = PillButton(title: "清除", size: 9, weight: .medium,
                                      bg: PanelTheme.accentRed.withAlphaComponent(0.26),
                                      radius: 7, height: 19)
        clearTreeBtn.onTap = { [weak self] in self?.clearTreesNow() }
        let tSp = NSView()
        tSp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let tSw = ToggleSwitchView()
        tSw.onTint = PanelTheme.accentMint
        tSw.isOn = Cfg.christmasTreesEnabled
        tSw.onTap = { [weak self] in self?.toggleChristmasTrees() }
        treeSwitch = tSw
        treeTopRow.addArrangedSubview(treeLbl)
        treeTopRow.addArrangedSubview(tSp)
        treeTopRow.addArrangedSubview(addTreeBtn)
        treeTopRow.addArrangedSubview(clearTreeBtn)
        treeTopRow.addArrangedSubview(tSw)
        partyStack.addArrangedSubview(treeTopRow)
        treeTopRow.widthAnchor.constraint(equalTo: partyStack.widthAnchor, constant: -20).isActive = true

        let treePosRow = NSStackView()
        treePosRow.orientation = .horizontal
        treePosRow.spacing = 4
        treePosRow.alignment = .centerY
        let posLbl = makeLabel("摆放位置", size: 9.5, color: PanelTheme.subText)
        posLbl.setContentHuggingPriority(.required, for: .horizontal)
        treePosRow.addArrangedSubview(posLbl)
        let treePillsRow = NSStackView()
        treePillsRow.orientation = .horizontal
        treePillsRow.distribution = .fillEqually
        treePillsRow.spacing = 4
        treePlacementPills.removeAll()
        for (idx, label) in ["Dock", "底部", "全部"].enumerated() {
            let p = PillButton(title: label, size: 9.5, weight: .medium,
                               bg: NSColor(calibratedWhite: 1, alpha: 0.05),
                               activeBg: PanelTheme.accentMint.withAlphaComponent(0.45),
                               radius: 7, height: 19)
            p.onTap = { [weak self] in self?.selectChristmasTreePlacement(idx) }
            treePillsRow.addArrangedSubview(p)
            treePlacementPills.append(p)
        }
        treePosRow.addArrangedSubview(treePillsRow)
        partyStack.addArrangedSubview(treePosRow)
        treePosRow.widthAnchor.constraint(equalTo: partyStack.widthAnchor, constant: -20).isActive = true

        // 圣诞伙伴团总开关 + 6 位角色自由留/加增减胶囊（点 − 移出 / 点中切留去 / 点 + 增员）
        let pupRow = NSStackView()
        pupRow.orientation = .horizontal
        pupRow.alignment = .centerY
        pupRow.spacing = 6
        let totalB = Cfg.buddyCounts.reduce(0, +)
        let pupT1 = makeLabel("🐾 圣诞伙伴团（\(totalB)位）", size: 10.5, weight: .semibold)
        buddyHeaderLabel = pupT1
        let pupT2 = makeLabel("点 −/+ 选留加，拖拽甩飞开伞/吸侧壁", size: 8.5, color: PanelTheme.subText)
        let pupTextCol = NSStackView(views: [pupT1, pupT2])
        pupTextCol.orientation = .vertical
        pupTextCol.alignment = .leading
        pupTextCol.spacing = 1
        let pupSw = ToggleSwitchView()
        pupSw.onTint = PanelTheme.accentGold
        pupSw.isOn = Cfg.dockBuddyEnabled
        pupSw.onTap = { [weak self] in self?.toggleDockBuddy() }
        buddySwitch = pupSw
        let pupSp = NSView()
        pupSp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pupRow.addArrangedSubview(pupTextCol)
        pupRow.addArrangedSubview(pupSp)
        pupRow.addArrangedSubview(pupSw)
        partyStack.addArrangedSubview(pupRow)
        pupRow.widthAnchor.constraint(equalTo: partyStack.widthAnchor, constant: -20).isActive = true

        let buddyRowsStack = NSStackView()
        buddyRowsStack.orientation = .vertical
        buddyRowsStack.spacing = 4
        buddyRowsStack.alignment = .leading
        buddyChips.removeAll()
        let buddyGroups: [[(SnowScene.BuddyKind, String)]] = [
            [(.puppy, "🐶"), (.penguin, "🐧"), (.reindeer, "🦌")],
            [(.gingerbread, "🧁"), (.polarBear, "🐻‍❄️"), (.elf, "🧝")],
        ]
        for group in buddyGroups {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = 4
            for (kind, emoji) in group {
                let cnt = Cfg.buddyCounts.indices.contains(kind.rawValue) ? Cfg.buddyCounts[kind.rawValue] : 1
                let chip = BuddyStepperChip(icon: emoji, count: cnt)
                chip.onDelta = { [weak self] delta in self?.adjustBuddy(kind, delta: delta) }
                row.addArrangedSubview(chip)
                buddyChips.append(chip)
            }
            buddyRowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: buddyRowsStack.widthAnchor).isActive = true
        }
        partyStack.addArrangedSubview(buddyRowsStack)
        buddyRowsStack.widthAnchor.constraint(equalTo: partyStack.widthAnchor, constant: -20).isActive = true

        leftCol.addArrangedSubview(partyCard)
        partyCard.widthAnchor.constraint(equalTo: leftCol.widthAnchor).isActive = true

        // --- 右栏 (253pt)：天气微调 + 铲雪车样式速度 ---
        let rightCol = NSStackView()
        rightCol.orientation = .vertical
        rightCol.alignment = .leading
        rightCol.spacing = 8
        rightCol.translatesAutoresizingMaskIntoConstraints = false
        rightCol.widthAnchor.constraint(equalToConstant: 253).isActive = true

        let weatherCard = CardView()
        let weatherStack = NSStackView()
        weatherStack.orientation = .vertical
        weatherStack.alignment = .leading
        weatherStack.spacing = 6.5
        weatherStack.edgeInsets = NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        weatherStack.translatesAutoresizingMaskIntoConstraints = false
        weatherCard.addSubview(weatherStack)
        NSLayoutConstraint.activate([
            weatherStack.topAnchor.constraint(equalTo: weatherCard.topAnchor),
            weatherStack.bottomAnchor.constraint(equalTo: weatherCard.bottomAnchor),
            weatherStack.leadingAnchor.constraint(equalTo: weatherCard.leadingAnchor),
            weatherStack.trailingAnchor.constraint(equalTo: weatherCard.trailingAnchor),
        ])
        weatherStack.addArrangedSubview(makeLabel("🌨️ 天气微调", size: 11, weight: .bold, color: PanelTheme.accentGold))

        let (sfRow, sfSlider, sfBadge) = sliderRow(
            title: "下雪强度", min: 40, max: 950, value: Double(Cfg.targetFlakes),
            leftHint: "微雪", rightHint: "暴雪",
            symbol: "snowflake",
            colors: [NSColor(calibratedRed: 0.36, green: 0.68, blue: 0.90, alpha: 1),
                     NSColor(calibratedRed: 0.78, green: 0.90, blue: 0.98, alpha: 1)],
            iconTint: NSColor(calibratedRed: 0.14, green: 0.34, blue: 0.68, alpha: 1),
            hasSnow: true
        ) { [weak self] v in self?.applySnowfall(v) }
        snowfallSlider = sfSlider; snowfallBadge = sfBadge
        weatherStack.addArrangedSubview(sfRow)

        let (fszRow, fszSlider, fszBadge) = sliderRow(
            title: "雪花大小", min: 0.55, max: 1.65, value: Double(Cfg.flakeSizeScale),
            leftHint: "细雪", rightHint: "鹅毛",
            symbol: "circle.hexagongrid.fill",
            colors: [PanelTheme.accentViolet, PanelTheme.accentCyan],
            iconTint: NSColor(calibratedRed: 0.22, green: 0.26, blue: 0.64, alpha: 1)
        ) { [weak self] v in self?.applyFlakeSize(v) }
        flakeSizeSlider = fszSlider; flakeSizeBadge = fszBadge
        weatherStack.addArrangedSubview(fszRow)

        let (wdRow, wdSlider, wdBadge) = sliderRow(
            title: "风力风向", min: -1.0, max: 1.0, value: Double(Cfg.windBias),
            leftHint: "← 左风", rightHint: "右风 →",
            symbol: "wind",
            colors: [PanelTheme.accentMint, PanelTheme.accentCyan],
            iconTint: NSColor(calibratedRed: 0.08, green: 0.42, blue: 0.52, alpha: 1),
            centered: true
        ) { [weak self] v in self?.applyWind(v) }
        windSlider = wdSlider; windBadge = wdBadge
        weatherStack.addArrangedSubview(wdRow)

        let (ddRow, ddSlider, ddBadge) = sliderRow(
            title: "积雪厚度", min: 10, max: 48, value: Double(Cfg.driftDepth),
            leftHint: "薄霜", rightHint: "深雪",
            symbol: "mountain.2.fill",
            colors: [NSColor(calibratedRed: 0.62, green: 0.80, blue: 0.96, alpha: 1), .white],
            iconTint: NSColor(calibratedRed: 0.14, green: 0.30, blue: 0.60, alpha: 1)
        ) { [weak self] v in self?.applyDrift(v) }
        driftSlider = ddSlider; driftBadge = ddBadge
        weatherStack.addArrangedSubview(ddRow)

        for r in [sfRow, fszRow, wdRow, ddRow] {
            r.widthAnchor.constraint(equalTo: weatherStack.widthAnchor, constant: -20).isActive = true
        }
        rightCol.addArrangedSubview(weatherCard)
        weatherCard.widthAnchor.constraint(equalTo: rightCol.widthAnchor).isActive = true

        // 铲雪小推车自定义卡片（4 款圣诞涂装 + 推车速度 + 清扫间隔）
        let plowCard = CardView()
        let plowStack = NSStackView()
        plowStack.orientation = .vertical
        plowStack.alignment = .leading
        plowStack.spacing = 6.5
        plowStack.edgeInsets = NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        plowStack.translatesAutoresizingMaskIntoConstraints = false
        plowCard.addSubview(plowStack)
        NSLayoutConstraint.activate([
            plowStack.topAnchor.constraint(equalTo: plowCard.topAnchor),
            plowStack.bottomAnchor.constraint(equalTo: plowCard.bottomAnchor),
            plowStack.leadingAnchor.constraint(equalTo: plowCard.leadingAnchor),
            plowStack.trailingAnchor.constraint(equalTo: plowCard.trailingAnchor),
        ])
        let plowHeader = NSStackView()
        plowHeader.orientation = .horizontal
        plowHeader.alignment = .centerY
        let plowTitle = makeLabel("🚜 铲雪车涂装与速度", size: 11, weight: .bold, color: PanelTheme.accentGold)
        let previewBtn = PillButton(title: "调配实时出车", size: 9.2, weight: .medium,
                                    activeBg: PanelTheme.accentMint.withAlphaComponent(0.28),
                                    showDot: true, radius: 8, height: 19)
        previewBtn.onTap = { [weak self] in self?.togglePlowLivePreview() }
        plowPreviewPill = previewBtn
        let plSp = NSView()
        plSp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        plowHeader.addArrangedSubview(plowTitle)
        plowHeader.addArrangedSubview(plSp)
        plowHeader.addArrangedSubview(previewBtn)
        plowStack.addArrangedSubview(plowHeader)
        plowHeader.widthAnchor.constraint(equalTo: plowStack.widthAnchor, constant: -20).isActive = true

        let plowStylesRow = NSStackView()
        plowStylesRow.orientation = .horizontal
        plowStylesRow.distribution = .fillEqually
        plowStylesRow.spacing = 5
        let plowDefs: [(String, [NSColor], NSColor)] = [
            ("经典黄", [NSColor(calibratedRed: 0.96, green: 0.72, blue: 0.14, alpha: 1), .black], PanelTheme.accentGold),
            ("圣诞红", [NSColor(calibratedRed: 0.84, green: 0.14, blue: 0.18, alpha: 1), .white], PanelTheme.accentRed),
            ("姜饼糖", [NSColor(calibratedRed: 0.64, green: 0.36, blue: 0.18, alpha: 1), NSColor(calibratedRed: 0.95, green: 0.25, blue: 0.30, alpha: 1), .white], PanelTheme.accentMint),
            ("冰晶雪", [NSColor(calibratedRed: 0.38, green: 0.74, blue: 0.98, alpha: 1), .white], PanelTheme.accentCyan),
        ]
        plowStylePills.removeAll()
        for (idx, item) in plowDefs.enumerated() {
            let p = PresetPill(title: item.0, dots: item.1, activeColor: item.2)
            p.onTap = { [weak self] in self?.selectPlowStyle(idx) }
            plowStylesRow.addArrangedSubview(p)
            plowStylePills.append(p)
        }
        plowStack.addArrangedSubview(plowStylesRow)
        plowStylesRow.widthAnchor.constraint(equalTo: plowStack.widthAnchor, constant: -20).isActive = true

        let (psRow, psSlider, psBadge) = sliderRow(
            title: "推车速度", min: 0.5, max: 2.2, value: Double(Cfg.plowSpeedScale),
            leftHint: "悠闲", rightHint: "疾风",
            symbol: {
                if #available(macOS 14.0, *) { return "gauge.with.dots.needle.67percent" }
                return "speedometer"
            }(),
            colors: [PanelTheme.accentRed, PanelTheme.accentGold],
            iconTint: NSColor(calibratedRed: 0.55, green: 0.16, blue: 0.10, alpha: 1)
        ) { [weak self] v in self?.applyPlowSpeed(v) }
        plowSpeedSlider = psSlider; plowSpeedBadge = psBadge
        plowStack.addArrangedSubview(psRow)
        psRow.widthAnchor.constraint(equalTo: plowStack.widthAnchor, constant: -20).isActive = true

        let sweepRow = NSStackView()
        sweepRow.orientation = .horizontal
        sweepRow.spacing = 4
        sweepRow.alignment = .centerY
        let swLbl = makeLabel("自动间隔", size: 9.5, color: PanelTheme.subText)
        swLbl.setContentHuggingPriority(.required, for: .horizontal)
        sweepRow.addArrangedSubview(swLbl)
        let swPillsRow = NSStackView()
        swPillsRow.orientation = .horizontal
        swPillsRow.distribution = .fillEqually
        swPillsRow.spacing = 4
        sweepIntervalPills.removeAll()
        for (idx, mins) in sweepOptions.enumerated() {
            let p = PillButton(title: "\(mins)分", size: 9.5, weight: .medium,
                               bg: NSColor(calibratedWhite: 1, alpha: 0.05),
                               activeBg: PanelTheme.accentGold.withAlphaComponent(0.45),
                               radius: 7, height: 19)
            p.onTap = { [weak self] in self?.selectSweepInterval(idx) }
            swPillsRow.addArrangedSubview(p)
            sweepIntervalPills.append(p)
        }
        sweepRow.addArrangedSubview(swPillsRow)
        plowStack.addArrangedSubview(sweepRow)
        sweepRow.widthAnchor.constraint(equalTo: plowStack.widthAnchor, constant: -20).isActive = true

        rightCol.addArrangedSubview(plowCard)
        plowCard.widthAnchor.constraint(equalTo: rightCol.widthAnchor).isActive = true

        // 顶部彩灯卡片（放在左栏，平衡左右栏高度）
        let garlandCard = CardView()
        let garlandStack = NSStackView()
        garlandStack.orientation = .vertical
        garlandStack.alignment = .leading
        garlandStack.spacing = 6.5
        garlandStack.edgeInsets = NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        garlandStack.translatesAutoresizingMaskIntoConstraints = false
        garlandCard.addSubview(garlandStack)
        NSLayoutConstraint.activate([
            garlandStack.topAnchor.constraint(equalTo: garlandCard.topAnchor),
            garlandStack.bottomAnchor.constraint(equalTo: garlandCard.bottomAnchor),
            garlandStack.leadingAnchor.constraint(equalTo: garlandCard.leadingAnchor),
            garlandStack.trailingAnchor.constraint(equalTo: garlandCard.trailingAnchor),
        ])

        let gHeader = NSStackView()
        gHeader.orientation = .horizontal
        gHeader.alignment = .centerY
        let gTitle = makeLabel("✨ 顶部彩灯", size: 11, weight: .bold, color: PanelTheme.accentGold)
        let gSpacer = NSView()
        gSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let gSwitch = ToggleSwitchView()
        gSwitch.onTint = PanelTheme.accentGold
        gSwitch.isOn = Cfg.garlandsEnabled
        gSwitch.onTap = { [weak self] in self?.toggleGarlands() }
        garlandSwitch = gSwitch
        gHeader.addArrangedSubview(gTitle)
        gHeader.addArrangedSubview(gSpacer)
        gHeader.addArrangedSubview(gSwitch)
        garlandStack.addArrangedSubview(gHeader)
        gHeader.widthAnchor.constraint(equalTo: garlandStack.widthAnchor, constant: -20).isActive = true

        let presetsRow = NSStackView()
        presetsRow.orientation = .horizontal
        presetsRow.distribution = .fillEqually
        presetsRow.spacing = 5
        let presetDefs: [(String, [NSColor])] = [
            ("经典", [.systemRed, .systemYellow, .systemGreen, .systemBlue]),
            ("暖光", [NSColor(calibratedRed: 1, green: 0.85, blue: 0.5, alpha: 1),
                    NSColor(calibratedRed: 1, green: 0.72, blue: 0.3, alpha: 1),
                    NSColor(calibratedRed: 1, green: 0.92, blue: 0.7, alpha: 1)]),
            ("冰晶", [NSColor(calibratedRed: 0.6, green: 0.86, blue: 1, alpha: 1),
                    NSColor(calibratedRed: 0.35, green: 0.68, blue: 1, alpha: 1),
                    .white]),
            ("糖果", [.systemPink, .systemMint, .systemRed, .white]),
        ]
        presetPills.removeAll()
        for (idx, item) in presetDefs.enumerated() {
            let pill = PresetPill(title: item.0, dots: item.1, activeColor: PanelTheme.accentCyan)
            pill.onTap = { [weak self] in self?.selectGarlandPreset(idx) }
            presetsRow.addArrangedSubview(pill)
            presetPills.append(pill)
        }
        garlandStack.addArrangedSubview(presetsRow)
        presetsRow.widthAnchor.constraint(equalTo: garlandStack.widthAnchor, constant: -20).isActive = true

        let (twRow, twSlider, twBadge) = sliderRow(
            title: "闪烁频率", min: 0.0, max: 1.0, value: Double(Cfg.garlandTwinkle),
            leftHint: "慢呼吸", rightHint: "派对",
            symbol: "sparkles",
            colors: [NSColor(calibratedRed: 0.98, green: 0.52, blue: 0.24, alpha: 1), PanelTheme.accentGold],
            iconTint: NSColor(calibratedRed: 0.55, green: 0.24, blue: 0.04, alpha: 1)
        ) { [weak self] v in self?.applyTwinkle(v) }
        twinkleSlider = twSlider; twinkleBadge = twBadge
        garlandStack.addArrangedSubview(twRow)
        twRow.widthAnchor.constraint(equalTo: garlandStack.widthAnchor, constant: -20).isActive = true

        leftCol.addArrangedSubview(garlandCard)
        garlandCard.widthAnchor.constraint(equalTo: leftCol.widthAnchor).isActive = true

        // 显示与屏幕卡片：全屏/大窗口隐藏 + 下雪屏幕 + Dock 放大震落
        let (displayCard, displayStack) = makeCardStack(spacing: 6.5)
        let dTitle = makeLabel("🖥 显示与屏幕", size: 11, weight: .bold, color: PanelTheme.accentGold)
        displayStack.addArrangedSubview(dTitle)

        let fsRow = NSStackView()
        fsRow.orientation = .horizontal
        fsRow.alignment = .centerY
        fsRow.spacing = 6
        let fsT1 = makeLabel("🙈 全屏或大窗口时隐藏", size: 10.5, weight: .semibold)
        let fsT2 = makeLabel("窗口铺满屏幕时自动收起", size: 8.5, color: PanelTheme.subText)
        let fsTextCol = NSStackView(views: [fsT1, fsT2])
        fsTextCol.orientation = .vertical
        fsTextCol.alignment = .leading
        fsTextCol.spacing = 0.5
        let fsSw = ToggleSwitchView()
        fsSw.onTint = PanelTheme.accentCyan
        fsSw.isOn = Cfg.hideInFullscreen
        fsSw.onTap = { [weak self] in self?.toggleHideInFullscreen() }
        fullscreenSwitch = fsSw
        let fsSp = NSView()
        fsSp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        fsRow.addArrangedSubview(fsTextCol)
        fsRow.addArrangedSubview(fsSp)
        fsRow.addArrangedSubview(fsSw)
        displayStack.addArrangedSubview(fsRow)
        fsRow.widthAnchor.constraint(equalTo: displayStack.widthAnchor, constant: -20).isActive = true

        // 多显示器下雪屏幕选择：主屏 / 副屏 / 全部（两块屏同时下雪更吃性能）
        let scrRow = NSStackView()
        scrRow.orientation = .horizontal
        scrRow.spacing = 4
        scrRow.alignment = .centerY
        let scrLbl = makeLabel("🖥 下雪屏幕", size: 10.5, weight: .semibold)
        scrLbl.setContentHuggingPriority(.required, for: .horizontal)
        scrRow.addArrangedSubview(scrLbl)
        let scrPillsRow = NSStackView()
        scrPillsRow.orientation = .horizontal
        scrPillsRow.distribution = .fillEqually
        scrPillsRow.spacing = 4
        snowScreenPills.removeAll()
        for (idx, label) in ["主屏", "副屏", "全部"].enumerated() {
            let p = PillButton(title: label, size: 9.5, weight: .medium,
                               bg: NSColor(calibratedWhite: 1, alpha: 0.05),
                               activeBg: PanelTheme.accentCyan.withAlphaComponent(0.45),
                               radius: 7, height: 19)
            p.onTap = { [weak self] in self?.selectSnowScreens(idx) }
            scrPillsRow.addArrangedSubview(p)
            snowScreenPills.append(p)
        }
        scrRow.addArrangedSubview(scrPillsRow)
        displayStack.addArrangedSubview(scrRow)
        scrRow.widthAnchor.constraint(equalTo: displayStack.widthAnchor, constant: -20).isActive = true

        // Dock 放大是否震落积雪与雪球开关（默认关闭，防止鼠标轻触 Dock 误震落雪球）
        let ddDockRow = NSStackView()
        ddDockRow.orientation = .horizontal
        ddDockRow.alignment = .centerY
        ddDockRow.spacing = 6
        let ddt1 = makeLabel("🧲 Dock 放大震落积雪", size: 10.5, weight: .semibold)
        let ddt2 = makeLabel("关闭后触碰 Dock 不掉雪球", size: 8.5, color: PanelTheme.subText)
        let ddCol = NSStackView(views: [ddt1, ddt2])
        ddCol.orientation = .vertical
        ddCol.alignment = .leading
        ddCol.spacing = 0.5
        let ddSw = ToggleSwitchView()
        ddSw.onTint = PanelTheme.accentViolet
        ddSw.isOn = Cfg.dockHoverDropSnow
        ddSw.onTap = { [weak self] in self?.toggleDockHoverDropSnow() }
        dockDropSwitch = ddSw
        let ddSp = NSView()
        ddSp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        ddDockRow.addArrangedSubview(ddCol)
        ddDockRow.addArrangedSubview(ddSp)
        ddDockRow.addArrangedSubview(ddSw)
        displayStack.addArrangedSubview(ddDockRow)
        ddDockRow.widthAnchor.constraint(equalTo: displayStack.widthAnchor, constant: -20).isActive = true

        leftCol.addArrangedSubview(displayCard)
        displayCard.widthAnchor.constraint(equalTo: leftCol.widthAnchor).isActive = true

        columns.addArrangedSubview(leftCol)
        columns.addArrangedSubview(rightCol)
        root.addArrangedSubview(columns)

        // 4. 底栏（省电模式 + 开机自启 + 辅助功能精确贴合 Dock 提示）
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 7
        let batBtn = PillButton(title: "🍃 省电模式", size: 10, weight: .medium,
                                activeBg: PanelTheme.accentMint.withAlphaComponent(0.32),
                                showDot: true, radius: 12, height: 23)
        batBtn.onTap = { [weak self] in self?.toggleSaveBattery() }
        batteryPill = batBtn

        let logBtn = PillButton(title: "⏻ 开机自启", size: 10, weight: .medium,
                                activeBg: PanelTheme.accentMint.withAlphaComponent(0.32),
                                showDot: true, radius: 12, height: 23)
        logBtn.onTap = { [weak self] in self?.toggleLogin() }
        loginPill = logBtn

        let saverBtn = PillButton(title: "🎄 圣诞屏保", size: 10, weight: .semibold,
                                  bg: PanelTheme.accentViolet.withAlphaComponent(0.34),
                                  radius: 12, height: 23)
        saverBtn.onTap = { [weak self] in self?.startAuroraScreensaverNow() }

        let idleBtn = PillButton(title: "⏱ 关", size: 9.5, weight: .medium,
                                 activeBg: PanelTheme.accentCyan.withAlphaComponent(0.32),
                                 showDot: true, radius: 12, height: 23)
        idleBtn.onTap = { [weak self] in self?.cycleScreensaverIdle() }
        saverIdlePill = idleBtn

        let axBtn = PillButton(title: "🎯 精确贴合 Dock（去授权）", size: 10, weight: .semibold,
                               textColor: NSColor(calibratedWhite: 0.08, alpha: 1.0),
                               bg: PanelTheme.accentGold.withAlphaComponent(0.95),
                               activeBg: PanelTheme.accentMint.withAlphaComponent(0.26),
                               showDot: true, radius: 12, height: 23)
        axBtn.onTap = { [weak self] in
            guard let self = self else { return }
            if self.scene.dockTracker.refreshTrust() {
                self.scene.dockAcc = 1.0
                self.refreshSettingsView()
            } else {
                self.scene.dockTracker.requestTrustAndOpenSettings()
                self.closeSettings()
            }
        }
        axPill = axBtn

        let tipTf = makeLabel("拖动雪球叠三层可成雪人 · 点击小狗互动", size: 9.5, color: PanelTheme.subText)
        tipLabel = tipTf

        let fSp = NSView()
        fSp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footer.addArrangedSubview(batBtn)
        footer.addArrangedSubview(logBtn)
        footer.addArrangedSubview(saverBtn)
        footer.addArrangedSubview(idleBtn)
        footer.addArrangedSubview(fSp)
        footer.addArrangedSubview(tipTf)
        footer.addArrangedSubview(axBtn)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -26).isActive = true

        // 覆盖全屏面板的透明雪点星尘与飘雪层（透传鼠标，不遮挡点击，让整张面板充满冬日氛围）
        let snowOverlay = PanelSnowOverlayView(frame: .zero)
        outer.addSubview(snowOverlay)
        NSLayoutConstraint.activate([
            snowOverlay.topAnchor.constraint(equalTo: outer.topAnchor),
            snowOverlay.bottomAnchor.constraint(equalTo: outer.bottomAnchor),
            snowOverlay.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
            snowOverlay.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
        ])

        refreshSettingsView()
        return outer
    }

    // MARK: - 控件状态同步

    func refreshSettingsView() {
        if stopRequested {
            statusBadgeLabel?.stringValue = "已暂停"
            statusDot?.layer?.backgroundColor = NSColor.systemGray.cgColor
            pausePill?.setTitle("▶ 继续")
            pausePill?.isSelectedState = true
        } else if hiddenForFullscreen {
            statusBadgeLabel?.stringValue = "全屏省电中"
            statusDot?.layer?.backgroundColor = PanelTheme.accentGold.cgColor
            pausePill?.setTitle("⏸ 暂停")
            pausePill?.isSelectedState = false
        } else {
            statusBadgeLabel?.stringValue = "正在飘雪"
            statusDot?.layer?.backgroundColor = PanelTheme.accentMint.cgColor
            pausePill?.setTitle("⏸ 暂停")
            pausePill?.isSelectedState = false
        }

        winToggle?.isOn = Cfg.snowOnWindows
        dockToggle?.isOn = Cfg.snowOnDock
        plowToggle?.isOn = Cfg.autoClear
        ballsToggle?.isOn = Cfg.snowballsEnabled

        snowfallSlider?.doubleValue = Double(Cfg.targetFlakes)
        snowfallBadge?.stringValue = " \(snowfallLabel(Cfg.targetFlakes)) "

        flakeSizeSlider?.doubleValue = Double(Cfg.flakeSizeScale)
        flakeSizeBadge?.stringValue = " \(flakeSizeLabel(Cfg.flakeSizeScale)) "

        windSlider?.doubleValue = Double(Cfg.windBias)
        windBadge?.stringValue = " \(windLabel(Cfg.windBias)) "

        driftSlider?.doubleValue = Double(Cfg.driftDepth)
        driftBadge?.stringValue = " \(Int(round(Cfg.driftDepth))) pt "

        for (idx, pill) in plowStylePills.enumerated() {
            pill.isSelectedState = (idx == Cfg.plowStyle)
        }
        plowPreviewPill?.isSelectedState = Cfg.plowLivePreview
        plowSpeedSlider?.doubleValue = Double(Cfg.plowSpeedScale)
        plowSpeedBadge?.stringValue = String(format: " %.1fx ", Cfg.plowSpeedScale)

        garlandSwitch?.isOn = Cfg.garlandsEnabled
        for (idx, pill) in presetPills.enumerated() {
            pill.isSelectedState = (idx == Cfg.garlandPreset)
        }
        twinkleSlider?.doubleValue = Double(Cfg.garlandTwinkle)
        twinkleBadge?.stringValue = " \(twinkleLabel(Cfg.garlandTwinkle)) "

        jinglePill?.isSelectedState = Cfg.jingle
        santaPill?.isSelectedState = Cfg.santaWithReindeer
        for (idx, pill) in sweepIntervalPills.enumerated() {
            pill.isSelectedState = (CGFloat(sweepOptions[idx] * 60) == Cfg.sweepInterval)
        }
        for (idx, pill) in deerIntervalPills.enumerated() {
            pill.isSelectedState = (CGFloat(reindeerOptions[idx] * 60) == Cfg.reindeerInterval)
        }
        treeSwitch?.isOn = Cfg.christmasTreesEnabled
        for (idx, pill) in treePlacementPills.enumerated() {
            pill.isSelectedState = (idx == Cfg.christmasTreePlacement)
        }
        for (idx, pill) in snowScreenPills.enumerated() {
            pill.isSelectedState = (idx == Cfg.snowScreens)
        }
        buddySwitch?.isOn = Cfg.dockBuddyEnabled
        refreshBuddyUI()
        dockDropSwitch?.isOn = Cfg.dockHoverDropSnow
        fullscreenSwitch?.isOn = Cfg.hideInFullscreen

        let trusted = scene.dockTracker.refreshTrust()
        let needDockAX = (Cfg.snowOnDock || Cfg.christmasTreesEnabled || Cfg.dockBuddyEnabled)
        axPill?.isHidden = !needDockAX
        tipLabel?.isHidden = needDockAX
        if trusted || !scene.dockIsEstimated {
            axPill?.setTitle("✅ 精确贴合 Dock 已开启")
            axPill?.setTextColor(PanelTheme.titleText)
            axPill?.isSelectedState = true
        } else {
            axPill?.setTitle("🎯 精确贴合 Dock（去授权）")
            axPill?.setTextColor(NSColor(calibratedWhite: 0.08, alpha: 1.0))
            axPill?.isSelectedState = false
        }

        batteryPill?.isSelectedState = Cfg.saveBattery
        loginPill?.isSelectedState = loginEnabled()
        saverIdlePill?.setTitle(idleLabel(Cfg.screensaverIdleSeconds))
        saverIdlePill?.isSelectedState = Cfg.screensaverIdleSeconds > 0
        refreshStatsLabels()
    }

    func refreshStatsLabels() {
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        flakesStatChip?.stringValue = fmt.string(from: NSNumber(value: Stats.shared.flakesToday)) ?? "\(Stats.shared.flakesToday)"
        snowmenStatChip?.stringValue = fmt.string(from: NSNumber(value: Stats.shared.snowmenBuilt)) ?? "\(Stats.shared.snowmenBuilt)"
        tripsStatChip?.stringValue = fmt.string(from: NSNumber(value: Stats.shared.plowTrips)) ?? "\(Stats.shared.plowTrips)"
    }

    private func snowfallLabel(_ n: Int) -> String {
        switch n {
        case ..<140: return "微雪"
        case ..<280: return "小雪"
        case ..<460: return "中雪"
        case ..<700: return "大雪"
        default: return "暴雪"
        }
    }

    private func flakeSizeLabel(_ s: CGFloat) -> String {
        switch s {
        case ..<0.75: return "细雪"
        case ..<0.95: return "轻盈"
        case ..<1.18: return "适中"
        case ..<1.42: return "蓬松"
        default: return "鹅毛"
        }
    }

    private func windLabel(_ w: CGFloat) -> String {
        if abs(w) < 0.08 { return "无风" }
        let dir = w < 0 ? "左风" : "右风"
        return abs(w) > 0.55 ? "强\(dir)" : dir
    }

    private func twinkleLabel(_ t: CGFloat) -> String {
        switch t {
        case ..<0.25: return "慢呼吸"
        case ..<0.55: return "微暖"
        case ..<0.80: return "欢快"
        default: return "派对"
        }
    }

    // MARK: - 交互动作

    func applySnowfall(_ v: Double) {
        let oldSpeed = Cfg.fallSpeed
        Cfg.targetFlakes = Int(round(v))
        snowfallBadge?.stringValue = " \(snowfallLabel(Cfg.targetFlakes)) "
        scenes.forEach { $0.rescaleFlakeSpeeds(from: oldSpeed, to: Cfg.fallSpeed) }
    }

    func applyFlakeSize(_ v: Double) {
        Cfg.flakeSizeScale = CGFloat(v)
        flakeSizeBadge?.stringValue = " \(flakeSizeLabel(Cfg.flakeSizeScale)) "
    }

    func applyWind(_ raw: Double) {
        var v = CGFloat(raw)
        if abs(v) < 0.05 { v = 0; windSlider?.doubleValue = 0 }
        Cfg.windBias = v
        windBadge?.stringValue = " \(windLabel(v)) "
    }

    func applyDrift(_ v: Double) {
        Cfg.driftDepth = CGFloat(round(v))
        driftBadge?.stringValue = " \(Int(Cfg.driftDepth)) pt "
        scenes.forEach { $0.syncDriftDepth() }
    }

    func applyTwinkle(_ v: Double) {
        Cfg.garlandTwinkle = CGFloat(v)
        twinkleBadge?.stringValue = " \(twinkleLabel(Cfg.garlandTwinkle)) "
    }

    func applyPlowSpeed(_ v: Double) {
        Cfg.plowSpeedScale = CGFloat(v)
        plowSpeedBadge?.stringValue = String(format: " %.1fx ", Cfg.plowSpeedScale)
        if Cfg.plowLivePreview && !scene.isPaused {
            scenes.forEach { $0.updatePlowSpeedLive(spawnIfIdle: false) }
            speedPreviewTimer?.invalidate()
            speedPreviewTimer = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self, Cfg.plowLivePreview, !self.scene.isPaused else { return }
                    self.scenes.forEach { $0.updatePlowSpeedLive(spawnIfIdle: true) }
                    self.refreshStatsLabels()
                }
            }
        }
    }

    func addTreeNow() {
        guard !scene.isPaused else { return }
        scenes.forEach { $0.addExtraTree() }
        treeSwitch?.isOn = true
    }

    func clearTreesNow() {
        scenes.forEach { $0.clearTreesOneByOne() }
    }

    func toggleDockHoverDropSnow() {
        Cfg.dockHoverDropSnow.toggle()
        dockDropSwitch?.isOn = Cfg.dockHoverDropSnow
    }

    func startAuroraScreensaverNow() {
        closeSettings()
        auroraSaver.start()
    }

    private func idleLabel(_ sec: Int) -> String {
        if sec <= 0 { return "⏱ 关" }
        return sec < 60 ? "⏱ \(sec)秒" : "⏱ \(sec / 60)分"
    }

    func cycleScreensaverIdle() {
        let options = [0, 30, 60, 180, 300, 600]
        let idx = options.firstIndex(of: Cfg.screensaverIdleSeconds) ?? 0
        Cfg.screensaverIdleSeconds = options[(idx + 1) % options.count]
        saverIdlePill?.setTitle(idleLabel(Cfg.screensaverIdleSeconds))
        saverIdlePill?.isSelectedState = Cfg.screensaverIdleSeconds > 0
    }

    func selectPlowStyle(_ idx: Int) {
        Cfg.plowStyle = max(0, min(3, idx))
        for (i, pill) in plowStylePills.enumerated() { pill.isSelectedState = (i == Cfg.plowStyle) }
        if Cfg.plowLivePreview && !scene.isPaused {
            scenes.forEach { $0.previewPlowStyle() }
            refreshStatsLabels()
        }
    }

    func togglePlowLivePreview() {
        Cfg.plowLivePreview.toggle()
        plowPreviewPill?.isSelectedState = Cfg.plowLivePreview
    }

    func toggleSantaWithReindeer() {
        Cfg.santaWithReindeer.toggle()
        santaPill?.isSelectedState = Cfg.santaWithReindeer
    }

    func toggleChristmasTrees() {
        Cfg.christmasTreesEnabled.toggle()
        treeSwitch?.isOn = Cfg.christmasTreesEnabled
        scenes.forEach { $0.setChristmasTrees(Cfg.christmasTreesEnabled, placement: Cfg.christmasTreePlacement) }
    }

    func selectSnowScreens(_ idx: Int) {
        let next = max(0, min(2, idx))
        for (i, pill) in snowScreenPills.enumerated() { pill.isSelectedState = (i == next) }
        guard next != Cfg.snowScreens else { return }
        Cfg.snowScreens = next
        rebuildOverlays()
        refreshStatusTitle()
    }

    func selectChristmasTreePlacement(_ idx: Int) {
        Cfg.christmasTreePlacement = max(0, min(2, idx))
        if !Cfg.christmasTreesEnabled {
            Cfg.christmasTreesEnabled = true
            treeSwitch?.isOn = true
        }
        for (i, pill) in treePlacementPills.enumerated() {
            pill.isSelectedState = (i == Cfg.christmasTreePlacement)
        }
        scenes.forEach { $0.setChristmasTrees(Cfg.christmasTreesEnabled, placement: Cfg.christmasTreePlacement) }
    }

    func refreshBuddyUI() {
        let activeTotal = Cfg.dockBuddyEnabled ? Cfg.buddyCounts.reduce(0, +) : 0
        buddyHeaderLabel?.stringValue = "🐾 圣诞伙伴团（\(activeTotal)位）"
        buddySwitch?.isOn = Cfg.dockBuddyEnabled
        for (idx, chip) in buddyChips.enumerated() where Cfg.buddyCounts.indices.contains(idx) {
            chip.count = Cfg.dockBuddyEnabled ? Cfg.buddyCounts[idx] : 0
        }
    }

    func adjustBuddy(_ kind: SnowScene.BuddyKind, delta: Int) {
        if delta < -1 {
            // 中间一键清零该角色
            let cur = Cfg.buddyCounts[kind.rawValue]
            for _ in 0..<cur { scene.adjustBuddyCount(kind: kind, delta: -1) }
        } else {
            scene.adjustBuddyCount(kind: kind, delta: delta)
        }
        refreshBuddyUI()
    }

    func toggleDockBuddy() {
        Cfg.dockBuddyEnabled.toggle()
        scenes.forEach { $0.setDockBuddyEnabled(Cfg.dockBuddyEnabled) }
        refreshBuddyUI()
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func toggleGarlands() {
        Cfg.garlandsEnabled.toggle()
        garlandSwitch?.isOn = Cfg.garlandsEnabled
        scenes.forEach { $0.rebuildGarlands() }
    }

    func selectGarlandPreset(_ idx: Int) {
        Cfg.garlandPreset = idx
        if !Cfg.garlandsEnabled {
            Cfg.garlandsEnabled = true
            garlandSwitch?.isOn = true
        }
        for (i, pill) in presetPills.enumerated() { pill.isSelectedState = (i == idx) }
        scenes.forEach { $0.rebuildGarlands() }
    }

    func toggleSnowOnWindows() {
        let next = !Cfg.snowOnWindows
        scenes.forEach { $0.setSnowOnWindows(next) }
        winToggle?.isOn = next
    }

    func toggleSnowOnDock() {
        let next = !Cfg.snowOnDock
        scenes.forEach { $0.setSnowOnDock(next) }
        dockToggle?.isOn = next
        refreshSettingsView()
    }

    func toggleAutoClear() {
        Cfg.autoClear.toggle()
        plowToggle?.isOn = Cfg.autoClear
    }

    func toggleSnowballs() {
        Cfg.snowballsEnabled.toggle()
        ballsToggle?.isOn = Cfg.snowballsEnabled
    }

    func buildSnowmanNow() {
        guard !scene.isPaused else { return }
        scenes.forEach { $0.buildRandomSnowman() }
        refreshStatsLabels()
    }

    func shakeItOffNow() {
        guard !scene.isPaused else { return }
        scenes.forEach { $0.shakeItOff() }
    }

    func snowBurstNow() {
        guard !scene.isPaused else { return }
        scenes.forEach { $0.snowBurst() }
    }

    func selectSweepInterval(_ idx: Int) {
        guard sweepOptions.indices.contains(idx) else { return }
        Cfg.sweepInterval = CGFloat(sweepOptions[idx] * 60)
        for (i, pill) in sweepIntervalPills.enumerated() { pill.isSelectedState = (i == idx) }
    }

    func selectReindeerInterval(_ idx: Int) {
        guard reindeerOptions.indices.contains(idx) else { return }
        Cfg.reindeerInterval = CGFloat(reindeerOptions[idx] * 60)
        for (i, pill) in deerIntervalPills.enumerated() { pill.isSelectedState = (i == idx) }
    }

    func toggleHideInFullscreen() {
        Cfg.hideInFullscreen.toggle()
        fullscreenSwitch?.isOn = Cfg.hideInFullscreen
        for o in overlays {
            o.applyCollectionBehavior()
            if o.window.isVisible { o.orderFrontOnActiveSpace() }
            o.evaluate(o.scene.hasFullscreenApp, immediate: true)
        }
    }

    func toggleSaveBattery() {
        Cfg.saveBattery.toggle()
        batteryPill?.isSelectedState = Cfg.saveBattery
        overlays.forEach { $0.view?.preferredFramesPerSecond = targetFrameRate() }
    }

    @objc func quitApp() {
        Stats.shared.flush()
        closeSettings()
        NSApp.terminate(nil)
    }

    @objc func toggleLogin() {
        let on = !loginEnabled()
        loginPill?.isSelectedState = on
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            self.setLogin(on)
            DispatchQueue.main.async {
                self.loginPill?.isSelectedState = self.loginEnabled()
            }
        }
    }

    func refreshStatusTitle() {
        let spinning = !stopRequested && !hiddenForFullscreen
        statusIconView?.setSpinning(spinning, dimmed: stopRequested)
    }

    @objc func togglePause() {
        pauseGeneration += 1
        let generation = pauseGeneration
        if !scene.isPaused && !stopRequested {
            stopRequested = true
            for o in overlays {
                o.scene.snowfallEnabled = false
                o.scene.clearAll()
                o.view?.isPaused = false
            }
            refreshStatusTitle()
            refreshSettingsView()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self = self,
                      self.pauseGeneration == generation,
                      self.stopRequested else { return }
                for o in self.overlays {
                    o.scene.clearAll()
                    o.scene.isPaused = true
                    o.view?.isPaused = true
                    o.window.orderOut(nil)
                }
            }
        } else {
            stopRequested = false
            for o in overlays {
                o.scene.clearAll()
                o.scene.snowfallEnabled = true
                o.scene.isPaused = false
                o.resetAndShow()
            }
            refreshStatusTitle()
            refreshSettingsView()
        }
    }

    @objc func sweepNow() {
        guard !scene.isPaused, !scene.cleanupActive else { return }
        scenes.forEach { $0.startCleanup(force: true) }
        refreshStatsLabels()
    }

    @objc func flyNow() {
        guard !scene.isPaused else { return }
        scenes.forEach { $0.startReindeer() }
    }

    @objc func summonSantaNow() {
        guard !scene.isPaused else { return }
        scenes.forEach { $0.startReindeer(forceWithSanta: true) }
    }

    @objc func toggleJingle() {
        Cfg.jingle.toggle()
        jinglePill?.isSelectedState = Cfg.jingle
    }

    @objc func screensChanged() {
        let screens = targetScreens()
        guard !screens.isEmpty else { return }
        if screens.count != overlays.count {
            rebuildOverlays()
        } else {
            for (o, screen) in zip(overlays, screens) { o.move(to: screen, frameRate: targetFrameRate()) }
        }
    }
}
