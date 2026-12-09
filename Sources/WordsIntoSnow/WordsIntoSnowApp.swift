import AppKit
import ApplicationServices
import SpriteKit

@main
struct WordsIntoSnowApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let input = InputPanel()
    private let lettering = Lettering()
    private let experience = ExperienceModeController()
    private weak var desktopKeyWindow: NSWindow?
    private var previousApplication: NSRunningApplication?
    private var overlay: OverlayWindow?
    private var snowView: SnowView?
    private var scene: SnowScene?
    private var screenNumber: NSNumber?
    private var statusItem: NSStatusItem?
    private let statusPanel = StatusPanel()
    private var snowplow: Snowplow?
    private let statusHint = HoverHint()
    private var aboutPanel: AboutPanel?
#if DEBUG
    private var devPanel: DevPanel?
#endif
    private var playing = false
    private var sculptureRevealed = false
    private enum Introduction {
        case firstLaunch
#if DEBUG
        case preview
#endif
    }
    private static let introductionCompletedKey = "SnowWordIntroductionCompleted"
    private static let introductionDockPendingKey = "SnowWordIntroductionDockPending"
    private var introduction: Introduction?
    private var awaitingIntroductionDock = false
    private var dockPermissionPanel: DockPermissionPanel?
    private var hasInputSurface = false
    private var overlayHidden = false
    private var displaySuspended = false
#if DEBUG
    private let devMode = Bundle.main.object(forInfoDictionaryKey: "SnowWordDevMode") as? Bool == true
        || CommandLine.arguments.contains("--dev")
    private var simulateDock = false
#else
    private let simulateDock = false
#endif
    private var dockSpan: CGRect?
    private var dockTimer: Timer?
    private var dockScanPending = false
    private var dockLastScan: TimeInterval = -.infinity
    private var globalPointer: Any?
    private var localPointer: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main else { return }
        screenNumber = number(of: screen)
        buildMenu()
        buildOverlay(on: screen)
        experience.onStateChanged = { [weak self] in self?.updateStatusControls() }
        experience.onSuspendDesktop = { [weak self] in self?.suspendDesktopForSnowfield() }
        experience.onRestoreDesktop = { [weak self] in self?.restoreDesktopFromSnowfield(focus: $0) }
        input.enableMiniActions { [weak self] in self?.toggleSnowfield() }
        input.onValidate = { [weak self] in self?.validateDraft($0) }
        input.onSubmit = { [weak self] text in self?.submit(text) }
        input.onHammerShelf = { [weak self] in self?.scene?.shatterAll() }
        input.onCrystalReleased = { [weak self] direction in self?.scene?.releaseCrystalSnow(direction: direction) }
        input.onMiniFrost = { [weak self] in self?.scene?.releaseMiniFrostSnow() }
        input.onSnowImpulse = { [weak self] impulse, ended in
            self?.scene?.respondToGlassDrag(impulse, ended: ended)
        }
        input.onSurfaceChanged = { [weak self] frame, motion in
            guard let self, self.hasInputSurface, !self.input.isHidingEntry || self.input.isVisible else { return }
            self.updateShelf(frame: frame, motion: motion)
        }
        input.floorAt = { [weak self] x in
            guard let self, let overlay = self.overlay, let scene = self.scene else {
                return screen.visibleFrame.minY
            }
            return overlay.frame.minY + scene.floorHeight(at: x - overlay.frame.minX)
        }
        installMonitors()
        dockTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.experience.isDesktop {
                self.experience.recoverAfterCameraPermission(isAppActive: NSApp.isActive,
                    now: ProcessInfo.processInfo.systemUptime)
            }
            if self.experience.isDesktop, !self.overlayHidden, !self.displaySuspended {
                self.scene?.recoverRendering()
            }
            self.inspectDock()
        }
        if UserDefaults.standard.bool(forKey: Self.introductionCompletedKey) {
            showEntry()
        } else if UserDefaults.standard.bool(forKey: Self.introductionDockPendingKey) {
            introduction = .firstLaunch
            awaitingIntroductionDock = true
            scene?.setIntroductionSnow(true)
        } else {
            startIntroduction(.firstLaunch)
        }
#if DEBUG
        if devMode { buildDevPanel(on: screen).orderFrontRegardless() }
#endif
        inspectDock()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        statusPanel.focusIfShown()
        experience.becameActive()
        if awaitingIntroductionDock || dockPermissionPanel?.isVisible == true { inspectDock(force: true) }
    }

    func applicationDidResignActive(_ notification: Notification) {
        statusPanel.close()
        if experience.isDesktop { input.applicationLostFocus() }
        else if !experience.awaitingCameraPermission { experience.dismiss() }
    }

    private func buildMenu() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "SnowWord")
        statusItem.button?.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggleStatusPanel)
        self.statusItem = statusItem
        statusPanel.onAction = { [weak self] action in self?.performStatusAction(action) }

        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "SnowWord")
        appMenu.addItem(withTitle: "About", action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        let openSnowfield = appMenu.addItem(withTitle: SnowfieldCopy.enter, action: #selector(toggleSnowfield),
                                           keyEquivalent: "f")
        openSnowfield.target = self
        openSnowfield.keyEquivalentModifierMask = [.command, .shift]
        appMenu.addItem(withTitle: "Toggle SnowWord Overlay", action: #selector(toggleOverlay),
                        keyEquivalent: "h").target = self
#if DEBUG
        if devMode {
            let panel = appMenu.addItem(withTitle: "Show Test Panel", action: #selector(showDevPanel),
                                        keyEquivalent: "d")
            panel.target = self
            panel.keyEquivalentModifierMask = [.command, .shift]
        }
#endif

        appMenu.addItem(withTitle: "Quit SnowWord", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func showAbout() {
        guard experience.isDesktop else { return }
        let panel = aboutPanel ?? AboutPanel()
        aboutPanel = panel
        if !panel.isVisible {
            let available = (overlay?.screen ?? NSScreen.main)?.visibleFrame
            if let available {
                panel.setFrameOrigin(CGPoint(x: available.midX - panel.frame.width / 2,
                                             y: available.midY - panel.frame.height / 2))
            } else {
                panel.center()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleStatusPanel() {
        guard let button = statusItem?.button else { return }
        statusHint.dismiss()
        updateStatusControls()
        statusPanel.toggle(relativeTo: button)
    }

    private func performStatusAction(_ action: StatusPanel.Action) {
        switch action {
        case .desktop:
            if experience.state == .snowfield { toggleSnowfield() }
        case .snowfield:
            if experience.isDesktop { toggleSnowfield() }
        case .overlay: toggleOverlay()
        case .input: toggleEntry()
        case .snowfall: toggleSnowfall()
        case .clearSnow: clearSnow()
        case .dockAccess: showDockAccess()
        case .about: showAbout()
        case .quit: NSApp.terminate(nil)
#if DEBUG
        case .showDevPanel: showDevPanel()
        case .reset: resetForDevelopment()
        case .introduction: previewIntroduction()
        case .example: loadExample()
        case .fillShelf: loadShelfSnow()
        case .simulateDock: toggleDevDock()
#endif
        }
        updateStatusControls()
    }

    private var canToggleEntry: Bool {
        experience.isDesktop && introduction == nil && !input.isHidingEntry && (!playing || sculptureRevealed)
    }

    private var canEnterSnowfield: Bool {
        !awaitingIntroductionDock && !displaySuspended && snowplow == nil
            && !input.isHidingEntry && snowView?.gestureIsActive != true
    }

    @objc private func toggleSnowfield() {
        guard experience.isDesktop else { experience.exit(); return }
        guard canEnterSnowfield, let screen = overlay?.screen ?? NSScreen.main else { return }
        do {
#if DEBUG
            try experience.enter(on: screen, devMode: devMode)
#else
            try experience.enter(on: screen)
#endif
        } catch {
            NSLog("Snowfield setup failed: %@", String(describing: error))
            let alert = NSAlert()
            alert.messageText = SnowfieldCopy.unavailable
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private func suspendDesktopForSnowfield() {
        desktopKeyWindow = NSApp.keyWindow
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost != NSRunningApplication.current {
            previousApplication = frontmost
        }
        scene?.setDisplayPaused(true)
        overlay?.ignoresMouseEvents = true
        input.ignoresMouseEvents = true
        input.setSurfaceSuspended(true)
    }

    private func restoreDesktopFromSnowfield(focus: Bool) {
        defer {
            desktopKeyWindow = nil
            previousApplication = nil
        }
        input.setSurfaceSuspended(overlayHidden)
        scene?.setDisplayPaused(overlayHidden || displaySuspended)
        updatePointerRouting()
        inspectDock()
        guard focus, !displaySuspended else { return }
        if let previousApplication, !previousApplication.isTerminated {
            previousApplication.activate()
        } else if let desktopKeyWindow, desktopKeyWindow.isVisible {
            desktopKeyWindow.makeKeyAndOrderFront(nil)
        }
    }

    @objc func mouseEntered(with event: NSEvent) {
        guard !statusPanel.isShown else { return }
#if DEBUG
        let title = devMode ? "SnowWord · Dev Mode" : "SnowWord"
#else
        let title = "SnowWord"
#endif
        statusHint.update(title, over: statusItem?.button)
    }

    @objc func mouseExited(with event: NSEvent) {
        statusHint.dismiss()
    }

#if DEBUG
    private func buildDevPanel(on screen: NSScreen) -> DevPanel {
        if let devPanel { return devPanel }
        let panel = DevPanel()
        panel.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .reset: self.resetForDevelopment()
            case .introduction: self.previewIntroduction()
            case .snowfield: self.toggleSnowfield()
            case .example: self.loadExample()
            case .fillShelf: self.loadShelfSnow()
            case .snowfall: self.toggleSnowfall()
            case .narrowDock: self.toggleDevDock()
            }
        }
        panel.place(on: screen)
        devPanel = panel
        updateStatusControls()
        return panel
    }

    @objc private func showDevPanel() {
        guard experience.isDesktop, devMode, let screen = overlay?.screen ?? NSScreen.main else { return }
        let panel = buildDevPanel(on: screen)
        if !screen.visibleFrame.intersects(panel.frame) { panel.place(on: screen) }
        panel.makeKeyAndOrderFront(nil)
    }
#endif

    private func buildOverlay(on screen: NSScreen) {
        let overlay = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless],
                                    backing: .buffered, defer: false)
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.isReleasedWhenClosed = false
        overlay.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        overlay.ignoresMouseEvents = true
        overlay.acceptsMouseMovedEvents = true

        let view = SnowView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.allowsTransparency = true
        view.ignoresSiblingOrder = true
        view.preferredFramesPerSecond = 30
        let scene = SnowScene(size: screen.frame.size)
        scene.onLineCleared = { [weak self] in self?.restoreEntry() }
        scene.onHitGeometryChanged = { [weak self, weak scene] in
            guard let self else { return }
            if self.playing { self.input.setShelfHammer(scene?.hasSnowwords == true) }
            self.updatePointerRouting()
        }
        view.onGestureChanged = { [weak self] in self?.updatePointerRouting() }

        overlay.contentView = view
        view.presentScene(scene)
        overlay.orderFrontRegardless()
        self.overlay = overlay
        snowView = view
        self.scene = scene
        layout(on: screen)
    }

    private func layout(on screen: NSScreen) {
        overlay?.setFrame(screen.frame, display: true)
        updateFloor(on: screen)
        input.configure(on: screen)
    }

    private func updateFloor(on screen: NSScreen) {
        let local = screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let width = min(510, screen.frame.width * 0.56)
        let simulated = CGRect(x: (screen.frame.width - width) / 2, y: 6,
                               width: width, height: max(56, local.minY) - 6)
        scene?.setFloor(visibleFrame: local, dock: simulateDock ? simulated : dockSpan)
    }

    private func inspectDock(force: Bool = false) {
        guard experience.isDesktop, !overlayHidden, !displaySuspended,
              let screen = overlay?.screen ?? NSScreen.main else { return }
        updateFloor(on: screen)
        if simulateDock {
            if awaitingIntroductionDock { finishIntroduction() }
            return
        }
        guard !dockScanPending, let displayID = number(of: screen) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let nearDock = NSEvent.mouseLocation.y <= screen.frame.minY + 120
        let checkingAccess = dockPermissionPanel?.isVisible == true
        let interval: TimeInterval = nearDock || checkingAccess ? 0.38 : 1.4
        guard force || now - dockLastScan >= interval else { return }
        dockLastScan = now
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            .first?.processIdentifier else {
            dockSpan = nil
            updateFloor(on: screen)
            updateDockAccess(on: screen)
            return
        }
        let display = CGDisplayBounds(displayID.uint32Value)
        let bottomInset = screen.visibleFrame.minY - screen.frame.minY
        dockScanPending = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let geometry = DockGeometry.bottomSpan(dockPID: pid, display: display, bottomInset: bottomInset)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.dockScanPending = false
                guard let screen = self.overlay?.screen ?? NSScreen.main,
                      self.number(of: screen) == displayID, !self.simulateDock else { return }
                self.dockSpan = geometry
                if self.experience.isDesktop {
                    self.updateFloor(on: screen)
                    self.updateDockAccess(on: screen)
                }
            }
        }
    }

    private func needsDockGeometry(on screen: NSScreen) -> Bool {
        dockSpan == nil && screen.visibleFrame.minY - screen.frame.minY >= DockGeometry.minimumReservedHeight
    }

    private func updateDockAccess(on screen: NSScreen) {
        guard !overlayHidden, !displaySuspended else { return }
        if !needsDockGeometry(on: screen) {
            if awaitingIntroductionDock {
                finishIntroduction()
            } else {
                dismissDockAccess()
            }
        } else if awaitingIntroductionDock {
            presentDockAccess(on: screen)
        } else if let dockPermissionPanel, dockPermissionPanel.isVisible {
            dockPermissionPanel.update(authorized: AXIsProcessTrusted())
        }
        if statusPanel.isShown { updateStatusControls() }
    }

    private func showDockAccess() {
        guard experience.isDesktop, !overlayHidden, !displaySuspended,
              let screen = overlay?.screen ?? NSScreen.main, needsDockGeometry(on: screen) else { return }
        presentDockAccess(on: screen, bringForward: true)
        inspectDock(force: true)
    }

    private func presentDockAccess(on screen: NSScreen, bringForward: Bool = false) {
        let panel: DockPermissionPanel
        if let existing = dockPermissionPanel {
            panel = existing
        } else {
            panel = DockPermissionPanel()
            panel.onContinue = { [weak self] in
                guard let self else { return }
                if self.awaitingIntroductionDock {
                    self.finishIntroduction()
                } else {
                    self.dismissDockAccess()
                }
            }
            dockPermissionPanel = panel
        }
        panel.update(authorized: AXIsProcessTrusted())
        if bringForward || !panel.isVisible { panel.present(on: screen) }
    }

    private func dismissDockAccess() {
        dockPermissionPanel?.orderOut(nil)
        dockPermissionPanel = nil
    }

    private func finishIntroduction() {
        guard let introduction else { return }
        if introduction == .firstLaunch {
            UserDefaults.standard.set(true, forKey: Self.introductionCompletedKey)
            UserDefaults.standard.removeObject(forKey: Self.introductionDockPendingKey)
        }
        // If permission was granted in System Settings, leave it in the foreground.
        let focus = dockPermissionPanel == nil || NSApp.isActive
        clearDockIntroduction()
        self.introduction = nil
        if focus { showEntry() } else { presentInput(focus: false) }
        scene?.setIntroductionSnow(false)
    }

    private func clearDockIntroduction() {
        awaitingIntroductionDock = false
        dismissDockAccess()
    }

    private func updateShelf(frame: CGRect, motion: InputPanel.SurfaceMotion = .placement) {
        guard let overlay else { return }
        scene?.setShelf(frame: frame.offsetBy(dx: -overlay.frame.minX, dy: -overlay.frame.minY),
                        compact: input.isCompact, pushing: motion == .compactDrag, deforming: motion == .paneDeformation)
    }

    private func showEntry() {
        guard !playing, !awaitingIntroductionDock else { return }
        if overlayHidden { toggleOverlay() }
        NSApp.activate(ignoringOtherApps: true)
        if input.isCompact {
            input.orderFrontRegardless()
            input.expandEntry()
        } else if input.isEditing {
            input.focusEntry()
        } else {
            presentInput()
        }
        updatePointerRouting()
    }

    private func presentInput(resetDraft: Bool = false, focus: Bool = true) {
        if !input.isVisible { input.alphaValue = 0 }
        input.showEntry(resetDraft: resetDraft, focus: focus)
        hasInputSurface = true
        updateShelf(frame: input.surfaceFrame)
        updateStatusControls()
    }

    @objc private func toggleOverlay() {
        guard experience.isDesktop else { return }
        defer { updateStatusControls() }
        overlayHidden.toggle()
        input.setSurfaceSuspended(overlayHidden)
        if overlayHidden {
            dockPermissionPanel?.orderOut(nil)
            snowplow?.stop()
            snowView?.clearGesture()
            scene?.setDisplayPaused(true)
            overlay?.ignoresMouseEvents = true
            overlay?.orderOut(nil)
            input.orderOut(nil)
        } else {
            overlay?.orderFrontRegardless()
            if hasInputSurface { input.orderFrontRegardless() }
            scene?.setDisplayPaused(displaySuspended)
            updatePointerRouting()
            inspectDock()
        }
    }

#if DEBUG
    @objc private func resetForDevelopment() {
        guard experience.isDesktop, devMode else { return }
        snowplow?.stop()
        if overlayHidden { toggleOverlay() }
        snowView?.clearGesture()
        clearDockIntroduction()
        introduction = nil
        scene?.reset()
        playing = false
        sculptureRevealed = false
        simulateDock = false
        updateStatusControls()
        if let screen = overlay?.screen { input.configure(on: screen, reset: true) }
        NSApp.activate(ignoringOtherApps: true)
        presentInput(resetDraft: true)
        updatePointerRouting()
        inspectDock()
    }

    @objc private func loadExample() {
        guard experience.isDesktop, devMode else { return }
        resetForDevelopment()
        _ = submit("Snowfall melt")
    }

    @objc private func loadShelfSnow() {
        guard experience.isDesktop, devMode else { return }
        if overlayHidden { toggleOverlay() }
        if !playing, !input.isCompact { showEntry() }
        scene?.seedShelf()
    }
#endif

    @objc private func toggleSnowfall() {
        guard experience.isDesktop else { return }
        scene?.toggleSnowfall()
        updateStatusControls()
    }

    @objc private func clearSnow() {
        guard experience.isDesktop, snowplow == nil, !displaySuspended, let overlay, let scene else { return }
        if overlayHidden { toggleOverlay() }
        let plow = Snowplow(display: overlay.frame, scene: scene, input: input)
        plow.onFinish = { [weak self] in
            guard let self else { return }
            self.snowplow = nil
            if !self.playing { self.finishInputAfterSculpture() }
            self.updateStatusControls()
        }
        snowplow = plow
        plow.start()
        updateStatusControls()
    }

#if DEBUG
    @objc private func toggleDevDock() {
        guard experience.isDesktop, devMode, let screen = overlay?.screen ?? NSScreen.main else { return }
        simulateDock.toggle()
        updateStatusControls()
        updateFloor(on: screen)
        inspectDock()
    }
#endif

    private func updateStatusControls() {
        let desktop = experience.isDesktop
        var state = StatusPanel.State()
        state.desktop = desktop
        state.snowfield = experience.state == .snowfield
        state.canEnterSnowfield = desktop && canEnterSnowfield
        state.overlayVisible = !overlayHidden
        state.inputVisible = hasInputSurface
        state.canToggleInput = canToggleEntry
        state.snowfall = scene?.snowfallEnabled ?? true
        state.canClearSnow = desktop && snowplow == nil && !displaySuspended
        if desktop, !overlayHidden, !displaySuspended, !simulateDock,
           let screen = overlay?.screen ?? NSScreen.main {
            state.canSetUpDockSnow = needsDockGeometry(on: screen)
        }
#if DEBUG
        state.developer = devMode
        state.simulatesDock = simulateDock
        devPanel?.update(snowfallEnabled: state.snowfall, simulatingDock: simulateDock)
#endif
        statusPanel.update(state)
    }

    private func restoreEntry() {
        defer { updateStatusControls() }
        playing = false
        sculptureRevealed = false
        if let introduction {
            guard !awaitingIntroductionDock else { return }
            if introduction == .firstLaunch {
                UserDefaults.standard.set(true, forKey: Self.introductionDockPendingKey)
            }
            awaitingIntroductionDock = true
            inspectDock(force: true)
        } else if !input.isSnowplowing {
            finishInputAfterSculpture()
        }
    }

    private func finishInputAfterSculpture() {
        guard hasInputSurface, !input.isHidingEntry else { return }
        input.finishSnow(focus: !overlayHidden && NSApp.isActive)
    }

    @objc private func toggleEntry() {
        guard canToggleEntry else { return }
        if hasInputSurface {
            hideInput()
        } else if playing {
            if overlayHidden { toggleOverlay() }
            input.showRestoredHammer(available: scene?.hasSnowwords == true)
            hasInputSurface = true
            updateShelf(frame: input.surfaceFrame)
            updatePointerRouting()
        } else {
            showEntry()
        }
    }

    private func hideInput() {
        if input.isSnowplowing { snowplow?.stop() }
        input.hideEntry { [weak self] in
            guard let self else { return }
            self.hasInputSurface = false
            self.scene?.setShelf(frame: nil)
            if self.introduction != nil { self.revealIntroduction() }
            self.updateStatusControls()
        }
    }

#if DEBUG
    @objc private func previewIntroduction() {
        guard experience.isDesktop, devMode else { return }
        startIntroduction(introduction ?? .preview)
    }
#endif

    private func startIntroduction(_ kind: Introduction) {
        clearDockIntroduction()
        snowplow?.stop()
        if overlayHidden { toggleOverlay() }
        snowView?.clearGesture()
        introduction = kind
        playing = true
        sculptureRevealed = false
        scene?.reset()
        scene?.setIntroductionSnow(true)
        updateStatusControls()
        if hasInputSurface {
            hideInput()
        } else {
            revealIntroduction()
        }
    }

    private func revealIntroduction() {
        guard let scene, let overlay else { return }
        let desktop = overlay.screen?.visibleFrame ?? overlay.frame
        guard let words = try? lettering.makeIntroduction(available: desktop.size,
                                                           heightLimit: scene.letteringHeightLimit),
              !words.isEmpty else {
            restoreEntry()
            return
        }
        scene.show(words, fadeDuration: 5.5, pointerGlyph: UInt8(Lettering.introductionTitle.count))
    }

    private func validateDraft(_ raw: String) -> String? {
        guard let scene, let overlay else { return nil }
        let desktop = overlay.screen?.visibleFrame ?? overlay.frame
        do {
            try lettering.validate(raw, available: desktop.size, heightLimit: scene.letteringHeightLimit)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func submit(_ raw: String) -> String? {
        guard experience.isDesktop, !playing, let scene, let overlay else { return nil }
        do {
            let desktop = overlay.screen?.visibleFrame ?? overlay.frame
            let words = try lettering.makeLayout(for: raw, available: desktop.size,
                                                  heightLimit: scene.letteringHeightLimit)
            guard !words.isEmpty else { throw SubmissionError.unsupported }
            playing = true
            sculptureRevealed = false
            updateStatusControls()
            let reveal: TimeInterval = 2
            input.beginSnowReveal(over: reveal)
            scene.show(words, fadeDuration: reveal) { [weak self] in
                guard let self else { return }
                self.sculptureRevealed = true
                self.input.presentHammer()
                self.updateStatusControls()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func installMonitors() {
        let movement: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp,
                                               .rightMouseDragged, .otherMouseDragged]
        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalPointer = NSEvent.addGlobalMonitorForEvents(
            matching: movement.union(presses)
        ) { [weak self] event in
            guard let self else { return }
            if !self.experience.isDesktop { self.experience.mouseDidTakeOver() }
            switch event.type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                self.statusPanel.dismissOnOutsidePress(at: NSEvent.mouseLocation)
                guard self.experience.isDesktop, !self.overlayHidden, !self.displaySuspended else { return }
                self.input.dismissMiniActions(unlessOver: NSEvent.mouseLocation)
                self.input.applicationLostFocus()
            default:
                self.updatePointerRouting()
            }
        }
        localPointer = NSEvent.addLocalMonitorForEvents(matching: movement.union(presses)) { [weak self] event in
            switch event.type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                self?.statusPanel.dismissOnOutsidePress(at: point)
                self?.input.dismissMiniActions(unlessOver: point)
            default:
                self?.updatePointerRouting()
            }
            return event
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(pause), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
    }

    private func updatePointerRouting() {
        guard experience.isDesktop, !overlayHidden, !displaySuspended,
              let overlay, let view = snowView, let scene else { return }
        let pointer = NSEvent.mouseLocation
        input.updatePointer(at: pointer)
        if view.gestureIsActive {
            overlay.ignoresMouseEvents = false
            return
        }
        let windowPoint = overlay.convertPoint(fromScreen: pointer)
        let point = scene.convertPoint(fromView: view.convert(windowPoint, from: nil))
        let canHit = !input.handlesDesktopPointer(at: pointer) && overlay.frame.contains(pointer) && scene.hit(at: point) != nil
        if overlay.ignoresMouseEvents == canHit { overlay.ignoresMouseEvents = !canHit }
    }

    @objc private func pause() {
        snowplow?.stop()
        displaySuspended = true
        statusPanel.close()
        dockPermissionPanel?.orderOut(nil)
        input.dismissMiniActions()
        experience.dismiss()
        snowView?.clearGesture()
        scene?.setDisplayPaused(true)
        overlay?.ignoresMouseEvents = true
        updateStatusControls()
    }

    @objc private func resume() {
        displaySuspended = false
        scene?.setDisplayPaused(overlayHidden || !experience.isDesktop)
        updatePointerRouting()
        if awaitingIntroductionDock { inspectDock(force: true) }
        updateStatusControls()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        snowplow?.stop()
        guard let screen = NSScreen.screens.first(where: { number(of: $0) == screenNumber })
                ?? NSScreen.main else { experience.dismiss(); return }
        if let frame = experience.presentationFrame {
            guard frame != screen.frame || screenNumber != number(of: screen) else { return }
            experience.dismiss(restoreFocus: NSApp.isActive)
        }
        if screenNumber != number(of: screen) { dockSpan = nil }
        screenNumber = number(of: screen)
        layout(on: screen)
        inspectDock()
    }

    private func number(of screen: NSScreen) -> NSNumber? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }

    func applicationWillTerminate(_ notification: Notification) {
        experience.onRestoreDesktop = nil
        experience.dismiss()
        snowplow?.stop()
        dockTimer?.invalidate()
        if let globalPointer { NSEvent.removeMonitor(globalPointer) }
        if let localPointer { NSEvent.removeMonitor(localPointer) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
