import Cocoa
import SpriteKit

/// 单块显示器上的雪景覆盖层：透明穿透窗口 + 本屏 SnowScene，
/// 并独立负责本屏的「全屏或大窗口时隐藏」（多显示器时每块屏各一个实例）。
@MainActor final class ScreenOverlay {
    let window: OverlayWindow
    let scene: SnowScene
    private(set) var hiddenForFullscreen = false
    /// 「可以重新显示」条件首次成立的时间；需持续稳定一段时间才真正显示，避免切换过渡期闪烁
    private var showPendingSince: CFTimeInterval?
    /// 本屏上次所在的桌面 ID：用于区分「本屏切换了桌面」和「另一块屏切换了桌面」
    private var lastSpaceID: UInt64?
    /// 由 AppDelegate 提供：用户是否手动暂停了下雪
    var isStopped: () -> Bool = { false }
    /// 隐藏 / 显示状态变化时回调（刷新菜单栏图标与面板）
    var onVisibilityChange: (() -> Void)?

    var view: SKView? { window.contentView as? SKView }

    init(screen: NSScreen, isPrimary: Bool, frameRate: Int) {
        window = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.sharingType = .none
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)

        let view = OverlaySKView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.allowsTransparency = true
        view.preferredFramesPerSecond = frameRate
        view.ignoresSiblingOrder = true
        scene = SnowScene(size: screen.frame.size)
        scene.hostScreen = screen
        scene.allowsBuddies = isPrimary
        scene.scaleMode = .resizeFill
        view.presentScene(scene)
        window.contentView = view
        applyCollectionBehavior()
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()

        scene.onFullscreenChange = { [weak self] isFS in
            self?.evaluate(isFS)
        }
        lastSpaceID = DisplaySpace.current(for: screen)
    }

    /// 显示器配置变化后重新贴合到指定屏幕
    func move(to screen: NSScreen, frameRate: Int) {
        scene.hostScreen = screen
        lastSpaceID = DisplaySpace.current(for: screen)
        window.setFrame(screen.frame, display: true)
        view?.preferredFramesPerSecond = frameRate
    }

    func close() {
        view?.isPaused = true
        window.orderOut(nil)
        window.close()
    }

    // MARK: - 桌面空间归属

    /// 开启「全屏/大窗口时隐藏」：覆盖层不加入所有桌面，也不进入全屏应用空间，只跟随当前桌面
    /// （切换桌面时由 spaceChanged 收起再淡入），滑动过程中目标桌面上不会出现雪；
    /// 关闭时恢复为所有桌面 + 全屏辅助窗口，允许在任何地方下雪。
    func applyCollectionBehavior() {
        window.collectionBehavior = Cfg.hideInFullscreen
            ? [.stationary, .ignoresCycle]
            : [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }

    /// 把覆盖层显示在本屏「当前」桌面上。
    /// 未加入所有桌面的窗口即使 orderOut 过，再次 orderFront 仍会回到它原来所属的桌面（看不见）；
    /// 因此先临时加入所有桌面再前置，下一轮 runloop 恢复归属，窗口就会留在当前活动桌面。
    func orderFrontOnActiveSpace() {
        guard Cfg.hideInFullscreen else {
            window.orderFrontRegardless()
            return
        }
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            self?.applyCollectionBehavior()
        }
    }

    // MARK: - 隐藏 / 显示

    /// 收起覆盖层并暂停渲染（幂等）
    func hide() {
        guard !hiddenForFullscreen else { return }
        hiddenForFullscreen = true
        view?.isPaused = true
        window.orderOut(nil)
        onVisibilityChange?()
    }

    /// 用户手动继续下雪时：清空隐藏状态并立即显示
    func resetAndShow() {
        hiddenForFullscreen = false
        showPendingSince = nil
        window.alphaValue = 1
        view?.isPaused = false
        orderFrontOnActiveSpace()
    }

    /// 根据「原生全屏」或「本屏大窗口」决定是否收起覆盖层；重复调用是幂等的。
    /// 收起立即执行；重新显示需条件稳定 0.8s（immediate 为 true 时跳过，用于用户手动关闭开关）。
    func evaluate(_ isFullscreen: Bool, immediate: Bool = false) {
        let stopped = isStopped()
        let shouldHide = Cfg.hideInFullscreen && !stopped && (isFullscreen || hasLargeWindow())
        if shouldHide {
            showPendingSince = nil
            hide()
        } else if hiddenForFullscreen {
            // 切换空间/应用的过渡期里窗口列表会短暂不一致，稳定后再显示，避免「闪一下」
            if !immediate && Cfg.hideInFullscreen && !stopped {
                let now = CACurrentMediaTime()
                guard let since = showPendingSince else { showPendingSince = now; return }
                guard now - since >= 0.8 else { return }
            }
            showPendingSince = nil
            hiddenForFullscreen = false
            if !stopped {
                scene.isPaused = false
                view?.isPaused = false
                window.alphaValue = 0
                orderFrontOnActiveSpace()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.35
                    window.animator().alphaValue = 1
                }
            }
            onVisibilityChange?()
        }
    }

    /// 常驻轮询入口：可见时结合场景自身的全屏检测；隐藏时场景已暂停，仅凭本屏窗口检测何时恢复
    func tick() {
        guard Cfg.hideInFullscreen || hiddenForFullscreen else { return }
        evaluate(hiddenForFullscreen ? false : scene.hasFullscreenApp)
    }

    /// 桌面空间切换（任一块屏）后调用
    func spaceChanged() {
        let nowSpace = DisplaySpace.current(for: scene.hostScreen)
        if let now = nowSpace, now == lastSpaceID {
            // 本屏桌面没变（是另一块屏切换了桌面或进入全屏）：不打断、不重置本屏雪景，只重新判断是否需要隐藏
            evaluate(hiddenForFullscreen ? false : scene.hasFullscreenApp)
            return
        }
        lastSpaceID = nowSpace
        scene.noteSpaceChange()
        scene.dockAcc = 1.0
        let stopped = isStopped()
        if Cfg.hideInFullscreen && !stopped {
            // 另一块屏切换桌面也会触发通知；本覆盖层仍在可见桌面上时只需重新判断，不必收起
            if window.isVisible && window.isOnActiveSpace {
                evaluate(scene.hasFullscreenApp)
                return
            }
            // 本屏切换了桌面：覆盖层已随旧桌面滑走，先收起，由轮询在条件稳定 0.8s 后淡入到新桌面（或继续隐藏）
            hide()
            showPendingSince = CACurrentMediaTime()
            return
        }
        guard !scene.isPaused, !stopped, !hiddenForFullscreen else { return }
        window.orderFrontRegardless()
        view?.isPaused = false
    }

    /// 本屏上当前可见的任一普通窗口（非本程序）覆盖可用区域（扣除菜单栏与 Dock）≥ 75% 时，视为「大窗口」。
    /// 原生全屏窗口铺满整屏，同样满足；只看本屏，不看前台应用，焦点在另一块屏幕上也能识别。
    func hasLargeWindow() -> Bool {
        guard let screen = scene.hostScreen ?? window.screen,
              let primary = NSScreen.screens.first else { return false }
        // NSScreen 坐标原点在主屏左下，CGWindow 坐标原点在主屏左上，需按主屏高度翻转 y 轴
        let vf = screen.visibleFrame
        let usable = CGRect(x: vf.minX, y: primary.frame.maxY - vf.maxY, width: vf.width, height: vf.height)
        guard usable.width > 0, usable.height > 0,
              let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let myPID = getpid()
        for w in info {
            guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != myPID,
                  ((w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) >= 0.05,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: bd as CFDictionary) else { continue }
            let overlap = b.intersection(usable)
            if !overlap.isNull && overlap.width * overlap.height >= usable.width * usable.height * 0.75 {
                return true
            }
        }
        return false
    }
}
