import AppKit

final class InputPanel: NSPanel, NSTextFieldDelegate {
    enum SurfaceMotion: Equatable {
        case placement, compactDrag, paneDeformation
    }

    static let height: CGFloat = 60
    static let preferredWidth: CGFloat = 410

    private static let caretColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.81, green: 0.89, blue: 0.99, alpha: 1)
        }
        return NSColor(srgbRed: 0.28, green: 0.39, blue: 0.53, alpha: 1)
    }

    private static let promptColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.61, green: 0.62, blue: 0.64, alpha: 0.72)
        }
        return NSColor(srgbRed: 0.49, green: 0.50, blue: 0.52, alpha: 0.78)
    }

    private static let lengthWarningColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 244 / 255, green: 154 / 255, blue: 171 / 255, alpha: 1)
        }
        return NSColor(srgbRed: 161 / 255, green: 61 / 255, blue: 88 / 255, alpha: 1)
    }

    private let glass = FrostedCapsule()
    private let miniEdgeFrost = GlassEdgeFrost(shape: .mini)
    private let host = GlassHandle()
    private let crystal = FrostedCapsule(ice: true)
    private let tether = GlassTether()
    private let minimizeButton = FloatingSnowButton()
    private let clearButton = FloatingSnowButton()
    private let hoverHint = HoverHint()
    private let preferences: UserDefaults
    private static let miniHintDismissedKey = "SnowWordMiniModesHintDismissed"
    private var miniModeHint: MiniModeHintPanel?
    private var miniActions: MiniActionsPanel?
    private var editorTrailing: NSLayoutConstraint?
    private var draftValidation: DispatchWorkItem?
    private var showingSnow = false
    private let compactButton = FloatingSnowButton()
    private static let extensionWidth: CGFloat = 43
    private static let compactSize = CGSize(width: 46, height: 46)

    private(set) var surfaceFrame: CGRect = .zero
    private(set) var isCompact = false
    private var dockedEdge: GlassEdge?
    private var currentDisplay: CGRect = .zero
    private var usableDisplay: CGRect = .zero
    private var expandedWidth = InputPanel.preferredWidth
    private var motionTimer: Timer?
    private struct Drag {
        let pointer: CGPoint
        let original: CGRect
        var timestamp: TimeInterval
        var velocity = CGVector.zero
        var moved = false
    }

    private var gesture: Drag?
    private var crystalOnLeft = false
    private var crystalPresented = false
    private var crystalProgress: CGFloat = 0
    private var crystalTimer: Timer?
    private var compactHovered = false
    private var hoverTimer: Timer?
    private(set) var isHidingEntry = false
    private var snowplowHome: CGRect?
    var isSnowplowing: Bool { snowplowHome != nil }
    private var shouldDockAfterExpansion = false
    private var lastShedding: TimeInterval = -.infinity
    private var lastHoverShedding: TimeInterval = -.infinity
    private var surfaceSuspended = false
    var onSurfaceChanged: ((CGRect, SurfaceMotion) -> Void)?
    var onCrystalReleased: ((CGFloat) -> Void)?
    var onMiniFrost: (() -> Void)?
    var onSnowImpulse: ((GlassDragImpulse, Bool) -> Void)?
    var floorAt: ((CGFloat) -> CGFloat)?
    private let input = NSTextField()
    private let submittedPrompt = SnowMagicPrompt()
    private let glow = CaretGlow(frame: .zero)
    private var caretUpdateScheduled = false
    private var caretPulsePending = false
    private let feedback = NSTextField(labelWithString: "")
    private(set) var isEditing = false
    var onValidate: ((String) -> String?)?
    var onSubmit: ((String) -> String?)?
    var onHammerShelf: (() -> Void)?

    private var draft: String { (input.currentEditor() as? NSTextView)?.string ?? input.stringValue }

    override var canBecomeKey: Bool { isEditing }
    override var canBecomeMain: Bool { false }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        super.init(contentRect: CGRect(x: 0, y: 0, width: Self.preferredWidth, height: Self.height),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        configureGlass()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(selectionChanged(_:)),
                           name: NSTextView.didChangeSelectionNotification, object: nil)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didResizeNotification] {
            center.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: self)
        }
    }

    func enableMiniActions(onDrawing: @escaping () -> Void) {
        let panel = MiniActionsPanel()
        panel.onKeyboard = { [weak self] in self?.expandEntry() }
        panel.onDrawing = onDrawing
        miniActions = panel
    }

    func dismissMiniActions(unlessOver point: CGPoint? = nil) {
        guard let miniActions, point.map({ miniActions.contains($0) || interactive(at: $0) }) != true else { return }
        miniActions.dismiss()
    }

    func showEntry(resetDraft: Bool = false, focus: Bool) {
        miniModeHint?.dismiss()
        if isHidingEntry {
            isHidingEntry = false
            restoreFullSize()
        }
        showingSnow = false
        isEditing = true
        submittedPrompt.dismiss()
        ignoresMouseEvents = false
        if resetDraft {
            makeFirstResponder(nil)
            input.stringValue = ""
        }
        input.isHidden = false
        // Restore responder eligibility before handing focus back to the field.
        input.alphaValue = 1
        validateDraft()
        glass.layoutSubtreeIfNeeded()
        if focus, !surfaceSuspended {
            focusEntry()
        } else if !isVisible, !surfaceSuspended {
            orderFrontRegardless()
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = 0.22
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            input.layer?.add(fade, forKey: "showEntry")
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            animator().alphaValue = 1
        }
    }

    func beginSnowReveal(over duration: TimeInterval) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        showingSnow = true
        miniEdgeFrost.resetFormation()
        hideEditor(duration: reduceMotion ? 0 : 0.13)
        ignoresMouseEvents = true
        submittedPrompt.reveal(over: duration, animated: !reduceMotion)
    }

    func presentHammer() {
        guard showingSnow, !isCompact else { return }
        let anchor = GlassEdge.hammerCenter(in: surfaceFrame)
        submittedPrompt.dismiss()
        isCompact = true
        dockedEdge = nil
        configureCompactControl()
        compactButton.isHidden = false
        compactButton.alphaValue = 1
        layoutCompactControl()
        let target = GlassEdge.place(size: Self.compactSize, around: anchor, in: movementArea(at: anchor.x))
        morph(to: target) { [weak self] in
            self?.styleCompactGlass(animated: true)
        }
    }

    func finishSnow(focus: Bool) {
        guard showingSnow else { return }
        showingSnow = false
        input.stringValue = ""
        submittedPrompt.dismiss()
        configureCompactControl()
        if focus, gesture == nil, !surfaceSuspended {
            motionTimer?.invalidate()
            motionTimer = nil
            expandEntry()
        } else if gesture == nil, dockedEdge == nil {
            motionTimer?.invalidate()
            motionTimer = nil
            dockAtDefaultPosition()
        } else {
            styleCompactGlass(animated: true)
            if isCompact { miniEdgeFrost.beginFormation() }
        }
    }

    private func hideEditor(duration: TimeInterval = 0.22) {
        isEditing = false
        draftValidation?.cancel()
        presentCrystal(false, animated: false)
        glow.follow(nil)
        makeFirstResponder(nil)
        feedback.stringValue = ""
        showClear(false)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            input.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.isEditing else { return }
            self.input.isHidden = true
        })
    }

    func hideEntry(completion: @escaping () -> Void) {
        guard !isHidingEntry else { return }
        let text = showingSnow ? "" : draft
        isHidingEntry = true
        miniModeHint?.dismiss()
        miniEdgeFrost.resetFormation()
        dismissMiniActions()
        draftValidation?.cancel()
        showingSnow = false
        submittedPrompt.dismiss()
        showClear(false)
        shouldDockAfterExpansion = false
        motionTimer?.invalidate()
        motionTimer = nil
        gesture = nil
        frostedHover(false, animated: false)
        isCompact = false
        isEditing = false
        ignoresMouseEvents = true
        presentCrystal(false, animated: false)
        glow.follow(nil)
        makeFirstResponder(nil)
        input.stringValue = text
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.isHidingEntry else { return }
            self.orderOut(nil)
            self.restoreFullSize()
            self.isHidingEntry = false
            completion()
        })
    }

    func showRestoredHammer(available: Bool) {
        miniEdgeFrost.resetFormation()
        showingSnow = true
        isCompact = true
        hideEditor(duration: 0)
        configureCompactControl()
        setShelfHammer(available)
        let anchor = GlassEdge.hammerCenter(in: defaultEntryFrame)
        place(GlassEdge.place(size: Self.compactSize, around: anchor, in: movementArea(at: anchor.x)))
        styleCompactGlass(animated: false)
        compactButton.isHidden = false
        compactButton.alphaValue = 1
        alphaValue = 1
        orderFrontRegardless()
    }

    func beginSnowplow() -> CGRect? {
        guard isVisible, isCompact, !compactButton.isHidden, !surfaceSuspended,
              !isHidingEntry, motionTimer == nil, gesture == nil else { return nil }
        snowplowHome = surfaceFrame
        miniModeHint?.dismiss()
        dismissMiniActions()
        frostedHover(false, animated: false)
        hoverHint.dismiss()
        ignoresMouseEvents = true
        return snowplowHome
    }

    func moveSnowplow(to center: CGPoint) {
        guard let home = snowplowHome else { return }
        place(CGRect(x: center.x - home.width / 2, y: center.y - home.height / 2,
                     width: home.width, height: home.height))
    }

    func endSnowplow() {
        guard let home = snowplowHome else { return }
        snowplowHome = nil
        place(home)
        updatePointer(at: NSEvent.mouseLocation)
    }

    private func restoreFullSize() {
        compactButton.isHidden = true
        glass.setClear(false)
        place(defaultEntryFrame)
        dockedEdge = nil
    }

    func focusEntry() {
        guard isEditing else { return }
        makeKeyAndOrderFront(nil)
        _ = makeFirstResponder(input)
        refreshCaret()
    }

    private func configureButton(_ button: NSButton, symbol: String, label: String,
                                 size: CGFloat, action: Selector, help: String? = nil) {
        button.isBordered = false
        button.focusRingType = .none
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
        button.contentTintColor = .labelColor
        button.target = self
        button.action = action
        button.setAccessibilityLabel(label)
        button.setAccessibilityHelp(help ?? label)
        button.autoresizingMask = [.width, .height]
    }

    func configure(on screen: NSScreen, reset: Bool = false) {
        let work = screen.visibleFrame
        if reset {
            miniModeHint?.dismiss()
            miniEdgeFrost.resetFormation()
            dismissMiniActions()
            motionTimer?.invalidate()
            motionTimer = nil
            gesture = nil
            shouldDockAfterExpansion = false
            frostedHover(false, animated: false)
            presentCrystal(false, animated: false)
        }
        currentDisplay = CGRect(x: work.minX, y: screen.frame.minY, width: work.width,
                                height: work.maxY - screen.frame.minY)
        usableDisplay = work
        expandedWidth = min(Self.preferredWidth, work.width * 0.74)
        if reset || surfaceFrame.isEmpty {
            isCompact = false
            showingSnow = false
            dockedEdge = nil
            compactButton.isHidden = true
            hoverHint.dismiss()
            glass.setClear(false)
            submittedPrompt.dismiss()
            place(defaultEntryFrame)
        } else if motionTimer == nil {
            let center = CGPoint(x: surfaceFrame.midX, y: surfaceFrame.midY)
            place(GlassEdge.place(size: isCompact ? Self.compactSize : expandedSize, around: center,
                                  in: movementArea(at: center.x), edge: isCompact ? dockedEdge : nil))
        }
    }

    private var expandedSize: CGSize { CGSize(width: expandedWidth, height: Self.height) }

    private var defaultEntryFrame: CGRect {
        let center = GlassEdge.defaultCenter(in: usableDisplay)
        return GlassEdge.place(size: expandedSize, around: center, in: movementArea(at: center.x))
    }

    private func movementArea(at x: CGFloat) -> CGRect {
        let floor = max(currentDisplay.minY, floorAt?(x) ?? currentDisplay.minY)
        return CGRect(x: currentDisplay.minX, y: floor, width: currentDisplay.width,
                      height: currentDisplay.maxY - floor)
    }

    private func localSurface(_ surface: CGRect) -> CGRect {
        CGRect(x: isCompact ? 6 : surface.minX - frame.minX, y: isCompact ? 6 : 0,
               width: surface.width, height: surface.height)
    }

    private func place(_ surface: CGRect, pushing: Bool = false) {
        hoverTimer?.invalidate()
        hoverTimer = nil
        surfaceFrame = surface
        let padding: CGFloat = isCompact ? 6 : 0
        let rightRoom = max(0, currentDisplay.maxX - surface.maxX)
        let leftRoom = max(0, surface.minX - currentDisplay.minX)
        crystalOnLeft = !isCompact && rightRoom < Self.extensionWidth && leftRoom > rightRoom
        let left = isCompact ? padding : (crystalOnLeft ? min(Self.extensionWidth, leftRoom) : 0)
        let right = isCompact ? padding : (crystalOnLeft ? 0 : min(Self.extensionWidth, rightRoom))
        let full = CGRect(x: surface.minX - left, y: surface.minY - padding,
                          width: surface.width + left + right, height: surface.height + 2 * padding)
        setFrame(full, display: false)
        let local = localSurface(surface)
        if crystalProgress > 0 && !isCompact {
            tether.frame = host.bounds
            shapeCrystal(at: crystalProgress)
            return
        }
        if glass.frame != local {
            glass.frame = local
            glass.layoutSubtreeIfNeeded()
        }
        layoutCompactControl()
        onSurfaceChanged?(surface, pushing ? .compactDrag : .placement)
    }

    func setSurfaceSuspended(_ suspended: Bool) {
        surfaceSuspended = suspended
        miniEdgeFrost.setSuspended(suspended)
        if suspended {
            miniModeHint?.dismiss()
            dismissMiniActions()
            hoverHint.dismiss()
            gesture = nil
            frostedHover(false, animated: false)
            presentCrystal(false, animated: false)
        }
    }

    private func frostedHover(_ hovered: Bool, animated: Bool = true) {
        guard compactHovered != hovered else { return }
        compactHovered = hovered
        hoverTimer?.invalidate()
        hoverTimer = nil
        let motion = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let local = localSurface(surfaceFrame)
        // Enlarge around the crown so resting snow remains on the top edge.
        let target = hovered && !showingSnow ? GlassEdge.hoveredMini(local) : local
        styleCompactGlass(animated: motion)
        if hovered {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastHoverShedding > 0.70 {
                lastHoverShedding = now
                onMiniFrost?()
            }
        }
        let start = glass.frame
        guard motion, start != target else {
            resizeHoveredGlass(to: target)
            return
        }
        let begun = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let time = CGFloat((ProcessInfo.processInfo.systemUptime - begun) / 0.29)
            if time >= 1 {
                timer.invalidate()
                self.hoverTimer = nil
                self.resizeHoveredGlass(to: target)
            } else {
                func spring(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
                    GlassSpring.interpolate(from: a, to: b, at: time, recoil: 7)
                }
                self.resizeHoveredGlass(to: CGRect(x: spring(start.minX, target.minX), y: spring(start.minY, target.minY),
                                                  width: spring(start.width, target.width), height: spring(start.height, target.height)))
            }
        }
        hoverTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func styleCompactGlass(animated: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.18 : 0
            glass.setClear(!showingSnow)
        }
        compactButton.setHoverRing(showingSnow && compactHovered)
    }

    private func layoutCompactControl() {
        let bounds = glass.bounds
        if showingSnow {
            let center = GlassEdge.hammerCenter(in: bounds)
            let side = min(Self.compactSize.height, bounds.height, bounds.width)
            compactButton.frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        } else {
            compactButton.frame = bounds
        }
    }

    private func configureCompactControl() {
        let label = showingSnow ? "Shatter Snow Words" : (miniActions == nil ? "Open Snow Input" : "Show SnowWord Actions")
        configureButton(compactButton, symbol: showingSnow ? "hammer" : "snowflake",
                        label: label, size: 19, action: #selector(activateCompactControl),
                        help: showingSnow ? "Snow Hammer" : "Snow Input")
        compactButton.isEnabled = true
    }

    private func resizeHoveredGlass(to target: CGRect) {
        glass.frame = target
        layoutCompactControl()
        glass.layoutSubtreeIfNeeded()
        onSurfaceChanged?(convertToScreen(glass.convert(glass.bounds, to: nil)), .placement)
    }

    func updatePointer(at point: CGPoint) {
        let windowPoint = convertPoint(fromScreen: point)
        clearButton.setHoverRing(!surfaceSuspended && isVisible && buttonContains(clearButton, windowPoint: windowPoint))
        guard !surfaceSuspended, !isSnowplowing, isVisible, isEditing || isCompact else {
            dismissMiniActions()
            hoverHint.dismiss()
            ignoresMouseEvents = true
            return
        }
        guard motionTimer == nil, gesture == nil else { hoverHint.dismiss(); return }
        updateHoverHint(at: windowPoint)
        let inside = interactive(at: point)
        if ignoresMouseEvents == inside { ignoresMouseEvents = !inside }
        if isCompact {
            if !showingSnow, !compactButton.isHidden {
                miniActions?.update(pointer: point, onMini: inside, mini: surfaceFrame, desktop: usableDisplay)
                if let miniModeHint {
                    if !miniModeHint.isVisible { showMiniModeHint() }
                    if let top = visibleMiniActionsTop {
                        miniModeHint.place(near: surfaceFrame, in: usableDisplay, above: top)
                    }
                    miniModeHint.updatePointer(at: point)
                }
            }
            frostedHover(inside)
            return
        }
        presentCrystal(inside)
        updateCrystalHover(at: windowPoint)
    }

    private func updateHoverHint(at point: CGPoint) {
        let button: FloatingSnowButton?
        if isCompact {
            let showHint = showingSnow || miniActions == nil
            button = showHint && buttonContains(compactButton, windowPoint: point) ? compactButton : nil
        } else if buttonContains(clearButton, windowPoint: point) {
            button = clearButton
        } else if crystalPresented && crystalProgress >= 0.99 && crystal.frame.contains(point) {
            button = minimizeButton
        } else {
            button = nil
        }
        hoverHint.update(button?.accessibilityHelp(), over: button)
    }

    private func inCrystalPassage(_ point: CGPoint) -> Bool {
        guard crystalPresented else { return false }
        let paneEdge = crystalOnLeft ? glass.frame.minX : glass.frame.maxX
        let drop = crystalPeel(at: 1).drop
        let connector = CGRect(x: min(paneEdge, drop.midX), y: drop.midY - 10,
                               width: abs(paneEdge - drop.midX), height: 20)
        return connector.contains(point)
    }

    func applicationLostFocus() {
        guard !surfaceSuspended, !isCompact, isVisible, !showingSnow, isEditing || motionTimer != nil else { return }
        if motionTimer != nil {
            shouldDockAfterExpansion = true
        } else {
            gesture = nil
            dockAtDefaultPosition()
        }
    }

    private func dockAtDefaultPosition() {
        let center = GlassEdge.defaultMiniCenter(size: Self.compactSize, in: usableDisplay)
        let destination = GlassEdge.place(size: Self.compactSize, around: center,
                                         in: movementArea(at: center.x), edge: .right)
        collapse(to: destination, edge: .right)
    }

    @discardableResult
    private func dockToNearestEdge(threshold: CGFloat? = nil) -> Bool {
        let center = CGPoint(x: surfaceFrame.midX, y: surfaceFrame.midY)
        let edgeBounds = threshold == nil
            ? (screen?.frame ?? currentDisplay) : movementArea(at: center.x)
        guard let edge = GlassEdge.nearest(to: surfaceFrame, in: edgeBounds, threshold: threshold) else { return false }

        let halfWidth = Self.compactSize.width / 2
        let parkingX: CGFloat
        switch edge {
        case .left: parkingX = currentDisplay.minX + GlassEdge.clearance + halfWidth
        case .right: parkingX = currentDisplay.maxX - GlassEdge.clearance - halfWidth
        case .bottom: parkingX = center.x
        }
        let destination = GlassEdge.place(size: Self.compactSize, around: center,
                                         in: movementArea(at: parkingX), edge: edge)
        collapse(to: destination, edge: edge)
        return true
    }

    func handlesDesktopPointer(at point: CGPoint) -> Bool {
        interactive(at: point) || miniActions?.contains(point) == true
    }

    private func interactive(at point: CGPoint) -> Bool {
        guard !surfaceSuspended, !isSnowplowing, isVisible else { return false }
        guard isEditing || isCompact else { return false }
        let shape: CGRect
        if isCompact && compactHovered && !showingSnow {
            shape = GlassEdge.hoveredMini(surfaceFrame)
        } else if !isCompact && crystalProgress > 0 {
            shape = convertToScreen(glass.frame)
        } else {
            shape = surfaceFrame
        }
        func contains(_ pane: CGRect) -> Bool {
            let radius = pane.height / 2
            let coreX = max(pane.minX + radius, min(pane.maxX - radius, point.x))
            return hypot(point.x - coreX, point.y - pane.midY) <= radius
        }
        if contains(shape) || (crystalPresented && contains(surfaceFrame)) { return true }
        let local = convertPoint(fromScreen: point)
        return inCrystalPassage(local) || (crystalPresented && crystalProgress > 0.71
                                          && crystal.frame.contains(local))
    }

    private func crystalPeel(at progress: CGFloat) -> GlassPeel {
        GlassPeel(progress: progress, pane: localSurface(surfaceFrame),
                  direction: crystalOnLeft ? -1 : 1, room: frame.width - surfaceFrame.width)
    }

    private func updateCrystalHover(at point: CGPoint) {
        let drop = crystal.frame
        let hovered = crystalPresented && crystalProgress >= 0.99 &&
            hypot(point.x - drop.midX, point.y - drop.midY) <= drop.height / 2
        crystal.setCrystalHover(hovered)
    }

    private func presentCrystal(_ visible: Bool, animated: Bool = true) {
        if !visible { crystal.setCrystalHover(false, animated: animated) }
        guard crystalPresented != visible || (!animated && !visible && crystalProgress > 0) else { return }
        crystalPresented = visible
        crystalTimer?.invalidate()
        crystalTimer = nil
        if visible {
            tether.frame = host.bounds
        }
        let target: CGFloat = visible ? 1 : 0
        let start = crystalProgress
        let motion = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !motion || start == target {
            shapeCrystal(at: target)
            return
        }
        let begun = ProcessInfo.processInfo.systemUptime
        let duration = (visible ? 0.58 : 0.29) * Double(abs(target - start))
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let time = min(1, CGFloat((ProcessInfo.processInfo.systemUptime - begun) / duration))
            let ease = time * time * (3 - 2 * time)
            self.shapeCrystal(at: start + (target - start) * ease)
            if time == 1 {
                timer.invalidate()
                self.crystalTimer = nil
            }
        }
        crystalTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func shapeCrystal(at progress: CGFloat) {
        let peel = crystalPeel(at: progress)
        if glass.frame != peel.pane {
            glass.frame = peel.pane
            glass.layoutSubtreeIfNeeded()
        }
        if crystal.frame != peel.drop {
            crystal.frame = peel.drop
            crystal.layoutSubtreeIfNeeded()
        }
        crystal.alphaValue = peel.opacity
        crystal.isHidden = peel.opacity == 0
        minimizeButton.frame = crystal.bounds
        minimizeButton.alphaValue = peel.iconOpacity
        let shoulder = crystalOnLeft ? peel.pane.minX + 10 : peel.pane.maxX - 10
        let direction: CGFloat = crystalOnLeft ? -1 : 1
        tether.reshape(shoulder: shoulder, into: peel.drop, neck: peel.neck, direction: direction)
        let detached = crystalPresented && crystalProgress < GlassPeel.separation && progress >= GlassPeel.separation
        crystalProgress = progress
        let pointer = convertPoint(fromScreen: NSEvent.mouseLocation)
        updateCrystalHover(at: pointer)
        updateHoverHint(at: pointer)
        onSurfaceChanged?(convertToScreen(peel.pane), .paneDeformation)
        if detached {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastShedding > 1 {
                lastShedding = now
                onCrystalReleased?(direction)
            }
        }
    }

    override func sendEvent(_ event: NSEvent) {
        guard !isSnowplowing else { return }
        let screenPoint = convertPoint(toScreen: event.locationInWindow)
        switch event.type {
        case .leftMouseDown:
            hoverHint.dismiss()
            let editor = input.convert(input.bounds, to: nil).insetBy(dx: -3, dy: -2)
            let onCrystal = crystalPresented && crystalProgress > 0.71 && crystal.frame.contains(event.locationInWindow)
            let onHandle = isEditing && !editor.contains(event.locationInWindow)
                && !onCrystal && !buttonContains(clearButton, windowPoint: event.locationInWindow)
            if (isCompact || onHandle), motionTimer == nil, interactive(at: screenPoint) {
                gesture = Drag(pointer: screenPoint, original: surfaceFrame, timestamp: event.timestamp)
                return
            }
        case .leftMouseDragged:
            if gesture != nil { moveDrag(to: screenPoint, timestamp: event.timestamp); return }
        case .leftMouseUp:
            if gesture != nil {
                moveDrag(to: screenPoint, timestamp: event.timestamp)
                endDrag(timestamp: event.timestamp)
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    private func moveDrag(to point: CGPoint, timestamp: TimeInterval) {
        guard var drag = gesture else { return }
        let delta = CGPoint(x: point.x - drag.pointer.x, y: point.y - drag.pointer.y)
        guard drag.moved || hypot(delta.x, delta.y) >= 4 else { return }
        if !drag.moved {
            miniModeHint?.dismiss()
            dismissMiniActions()
            frostedHover(false, animated: false)
            presentCrystal(false, animated: false)
        }
        drag.moved = true
        gesture = drag
        let center = CGPoint(x: drag.original.midX + delta.x, y: drag.original.midY + delta.y)
        let next = GlassEdge.place(size: drag.original.size, around: center, in: movementArea(at: center.x))
        let dx = next.midX - surfaceFrame.midX
        let dy = next.midY - surfaceFrame.midY
        guard hypot(dx, dy) > 0.16 else { return }
        let elapsed = CGFloat(max(1 / 120, min(0.12, timestamp - drag.timestamp)))
        let last = timestamp - drag.timestamp > 0.15 ? .zero : drag.velocity
        let velocity = CGVector(dx: last.dx * 0.25 + dx / elapsed * 0.75,
                                dy: last.dy * 0.25 + dy / elapsed * 0.75)
        drag.velocity = velocity
        drag.timestamp = timestamp
        gesture = drag
        place(next, pushing: isCompact)
        onSnowImpulse?(GlassDragImpulse(velocity: velocity,
                                        change: CGVector(dx: velocity.dx - last.dx, dy: velocity.dy - last.dy),
                                        elapsed: elapsed), false)
    }

    private func endDrag(timestamp: TimeInterval) {
        guard let drag = gesture else { return }
        gesture = nil
        if !drag.moved {
            if isCompact { activateCompactControl() } else { focusEntry() }
            updatePointer(at: NSEvent.mouseLocation)
            return
        }
        let carry = timestamp - drag.timestamp < 0.16 ? drag.velocity : .zero
        onSnowImpulse?(GlassDragImpulse(velocity: .zero,
                                        change: CGVector(dx: -carry.dx, dy: -carry.dy), elapsed: 0), true)

        if !dockToNearestEdge(threshold: isCompact ? nil : GlassEdge.snapDistance) {
            dockedEdge = nil
            if isEditing { validateDraft() }
            updatePointer(at: NSEvent.mouseLocation)
        }
    }

    private func collapse(to destination: CGRect, edge: GlassEdge?) {
        guard motionTimer == nil else { return }
        let firstShrinkCandidate = !isCompact && isEditing && !showingSnow
        dockedEdge = edge
        dismissMiniActions()
        frostedHover(false, animated: false)
        presentCrystal(false, animated: false)
        if !isCompact {
            let text = isEditing ? draft : nil
            isCompact = true
            configureCompactControl()
            if let text {
                hideEditor()
                input.stringValue = text
            }
            ignoresMouseEvents = false
        }
        morph(to: destination) { [weak self] in
            guard let self else { return }
            self.styleCompactGlass(animated: false)
            if !self.showingSnow { self.miniEdgeFrost.beginFormation() }
            if self.compactButton.isHidden {
                self.compactButton.alphaValue = 0
                self.compactButton.isHidden = false
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
                    self.compactButton.animator().alphaValue = 1
                }
            }
            if firstShrinkCandidate || self.miniModeHint != nil { self.showMiniModeHint() }
        }
    }

    private var visibleMiniActionsTop: CGFloat? {
        guard let miniActions, miniActions.isVisible else { return nil }
        return miniActions.frame.maxY
    }

    private func showMiniModeHint() {
        guard isVisible, isCompact, !surfaceSuspended, !showingSnow,
              !preferences.bool(forKey: Self.miniHintDismissedKey) else { return }
        let hint = miniModeHint ?? MiniModeHintPanel()
        hint.onClose = { [weak self] in
            self?.preferences.set(true, forKey: Self.miniHintDismissedKey)
            self?.miniModeHint = nil
        }
        miniModeHint = hint
        hint.present(near: surfaceFrame, in: usableDisplay, above: visibleMiniActionsTop)
    }

    @objc private func activateCompactControl() {
        guard isCompact, motionTimer == nil, !surfaceSuspended, !isSnowplowing else { return }
        if showingSnow {
            if compactButton.isEnabled { onHammerShelf?() }
        } else if let miniActions {
            miniActions.show(near: surfaceFrame, in: usableDisplay)
        } else {
            expandEntry()
        }
    }

    func expandEntry() {
        guard isCompact, !showingSnow, motionTimer == nil, !surfaceSuspended, !isSnowplowing else { return }
        miniModeHint?.dismiss()
        dismissMiniActions()
        miniEdgeFrost.resetFormation()
        NSApp.activate(ignoringOtherApps: true)
        let target = defaultEntryFrame
        let center = CGPoint(x: target.midX, y: target.midY)
        shouldDockAfterExpansion = false
        frostedHover(false, animated: false)
        isCompact = false
        compactButton.isHidden = true
        glass.setClear(false)
        dockedEdge = nil
        place(GlassEdge.place(size: Self.compactSize, around: center, in: movementArea(at: center.x)))
        morph(to: target) { [weak self] in
            guard let self else { return }
            let lostFocus = self.shouldDockAfterExpansion
            self.shouldDockAfterExpansion = false
            self.showEntry(focus: !lostFocus && NSApp.isActive)
            if lostFocus || !NSApp.isActive { self.applicationLostFocus() }
        }
    }

    /// The same interpolated frame drives the glass and the snow collider.
    private func morph(to destination: CGRect, completion: @escaping () -> Void) {
        let start = surfaceFrame
        if start == destination || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            place(destination)
            completion()
            updatePointer(at: NSEvent.mouseLocation)
            return
        }
        let begun = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let elapsed = (ProcessInfo.processInfo.systemUptime - begun) / 0.48
            guard elapsed < 1 else {
                timer.invalidate()
                self.place(destination)
                self.motionTimer = nil
                completion()
                self.updatePointer(at: NSEvent.mouseLocation)
                return
            }
            let time = CGFloat(elapsed)
            func spring(_ a: CGFloat, _ b: CGFloat, _ recoil: CGFloat) -> CGFloat {
                GlassSpring.interpolate(from: a, to: b, at: time, recoil: recoil)
            }
            let width = spring(start.width, destination.width, 86)
            let height = spring(start.height, destination.height, 55)
            let midX = spring(start.midX, destination.midX, 38)
            let midY = spring(start.midY, destination.midY, 34)
            self.place(CGRect(x: midX - width / 2, y: midY - height / 2, width: width, height: height))
        }
        motionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func minimizeEntry() {
        guard !isCompact, isEditing else { return }
        dockAtDefaultPosition()
    }

    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            guard !textView.hasMarkedText() else { return false }
            submitEntry()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            guard !textView.hasMarkedText() else { return false }
            minimizeEntry()
            return true
        }
        return false
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        refreshCaret()
    }

    func controlTextDidChange(_ notification: Notification) {
        validateDraft()
        caretPulsePending = true
        refreshCaret()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        refreshCaret()
    }

    @objc private func selectionChanged(_ notification: Notification) {
        guard let editor = input.currentEditor(), notification.object as? NSText === editor else { return }
        refreshCaret()
    }

    @objc private func windowChanged(_ notification: Notification) {
        refreshCaret()
    }

    private func refreshCaret() {
        guard !caretUpdateScheduled else { return }
        caretUpdateScheduled = true
        // AppKit lays out the field editor and scrolls it after the edit notification.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.caretUpdateScheduled = false
            let pulse = self.caretPulsePending
            self.caretPulsePending = false
            self.updateCaret(pulse: pulse)
        }
    }

    private func updateCaret(pulse: Bool) {
        guard isEditing, isKeyWindow, let editor = input.currentEditor() as? NSTextView,
              firstResponder === editor else {
            glow.follow(nil)
            return
        }
        editor.isAutomaticTextCompletionEnabled = false
        editor.insertionPointColor = Self.caretColor
        guard editor.selectedRange.length == 0 else { glow.follow(nil); return }
        let caret = editor.firstRect(forCharacterRange: editor.selectedRange, actualRange: nil)
        guard caret.height > 0 else { glow.follow(nil); return }
        let local = glass.convert(convertFromScreen(caret), from: nil)
        let field = glass.convert(input.bounds, from: input)
        let x = max(field.minX, min(field.maxX, local.minX))
        glow.follow(CGPoint(x: x, y: local.minY + 9), pulse: pulse)
    }

    override func cancelOperation(_ sender: Any?) {
        if isEditing { minimizeEntry() }
    }

    private func buttonContains(_ button: NSButton, windowPoint: CGPoint) -> Bool {
        !button.isHidden && button.convert(button.bounds, to: nil).contains(windowPoint)
    }

    private func showClear(_ visible: Bool) {
        clearButton.isHidden = !visible
        editorTrailing?.constant = visible ? -55 : -29
        let mouse = convertPoint(fromScreen: NSEvent.mouseLocation)
        clearButton.setHoverRing(visible && isVisible && buttonContains(clearButton, windowPoint: mouse))
    }

    func setShelfHammer(_ available: Bool) {
        if showingSnow { compactButton.isEnabled = available }
    }

    private func validateDraft() {
        draftValidation?.cancel()
        let text = draft
        showClear(!text.isEmpty)
        let editor = input.currentEditor() as? NSTextView
        if editor?.hasMarkedText() == true {
            feedback.stringValue = ""
            return
        }
        let color: NSColor = text.count > Lettering.maximumCharacters ? Self.lengthWarningColor : .labelColor
        if input.textColor != color { input.textColor = color }
        if let editor, editor.textColor != color { editor.textColor = color }
        feedback.textColor = color
        do {
            _ = try Lettering.checkedText(text)
        } catch SubmissionError.blank {
            feedback.stringValue = ""
            return
        } catch {
            feedback.stringValue = error.localizedDescription
            return
        }
        feedback.stringValue = ""
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isEditing, self.draft == text,
                  (self.input.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            let message = self.onValidate?(text)
            self.feedback.stringValue = message ?? ""
        }
        draftValidation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: work)
    }

    @objc private func submitEntry() {
        guard isEditing, (input.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        if let message = onSubmit?(draft) {
            feedback.stringValue = message
        }
    }

    @objc private func clearEntry() {
        guard isEditing else { return }
        focusEntry()
        if let editor = input.currentEditor() as? NSTextView {
            editor.unmarkText()
            editor.selectAll(nil)
            editor.delete(nil)
        } else {
            input.stringValue = ""
        }
        validateDraft()
        refreshCaret()
    }

    private func configureGlass() {
        contentView = host
        host.addSubview(tether)
        host.addSubview(glass)
        miniEdgeFrost.autoresizingMask = [.width, .height]
        miniEdgeFrost.frame = glass.bounds
        glass.addSubview(miniEdgeFrost)
        crystal.isHidden = true
        host.addSubview(crystal)
        configureButton(minimizeButton, symbol: "minus", label: "Minimize Snow Input", size: 12,
                        action: #selector(minimizeEntry), help: "Snowflake Mode")
        crystal.addSubview(minimizeButton)
        configureCompactControl()
        compactButton.isHidden = true
        glass.addSubview(compactButton)
        configureButton(clearButton, symbol: "xmark", label: "Clear Draft", size: 13,
                        action: #selector(clearEntry), help: "Draft Eraser")
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.isHidden = true

        input.translatesAutoresizingMaskIntoConstraints = false
        input.wantsLayer = true
        input.isBezeled = false
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        let entryFont = NSFont.systemFont(ofSize: 19)
        input.font = entryFont
        input.textColor = .labelColor
        input.alignment = .left
        input.usesSingleLineMode = true
        input.cell?.wraps = false
        input.cell?.isScrollable = true
        input.placeholderAttributedString = NSAttributedString(string: "Type and press 'return' to create SnowWords.", attributes: [
            .foregroundColor: Self.promptColor,
            .font: NSFont.systemFont(ofSize: 17)
        ])
        input.delegate = self
        input.target = self
        input.action = #selector(submitEntry)

        feedback.translatesAutoresizingMaskIntoConstraints = false
        feedback.font = .systemFont(ofSize: 10)
        feedback.textColor = input.textColor
        feedback.alignment = .left
        submittedPrompt.translatesAutoresizingMaskIntoConstraints = false
        submittedPrompt.isHidden = true
        glow.frame = glass.bounds
        glow.autoresizingMask = [.width, .height]
        glass.addSubview(glow)
        glass.addSubview(input)
        glass.addSubview(feedback)
        glass.addSubview(submittedPrompt)
        glass.addSubview(clearButton)
        let trailing = input.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -29)
        trailing.priority = .defaultHigh
        editorTrailing = trailing
        let promptTrailing = submittedPrompt.trailingAnchor.constraint(lessThanOrEqualTo: glass.trailingAnchor, constant: -55)
        promptTrailing.priority = .defaultHigh
        NSLayoutConstraint.activate([
            clearButton.widthAnchor.constraint(equalToConstant: 32),
            clearButton.heightAnchor.constraint(equalToConstant: 32),
            clearButton.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -14),
            submittedPrompt.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 29),
            submittedPrompt.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
            promptTrailing,
            input.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 29),
            input.widthAnchor.constraint(greaterThanOrEqualToConstant: 1),
            trailing,
            // Reserve the editor's full line even when the smaller placeholder is showing.
            input.heightAnchor.constraint(equalToConstant: NSLayoutManager().defaultLineHeight(for: entryFont)),
            input.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -18),
            feedback.leadingAnchor.constraint(equalTo: input.leadingAnchor),
            feedback.trailingAnchor.constraint(equalTo: input.trailingAnchor),
            feedback.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -4)
        ])
        input.setAccessibilityLabel("Snow Word Input")
    }
}
