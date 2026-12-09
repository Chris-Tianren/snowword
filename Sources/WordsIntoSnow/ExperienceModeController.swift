import AppKit
import QuartzCore

final class ExperienceModeController {
    enum State { case desktop, entering, snowfield, exiting }

    private(set) var state: State = .desktop {
        didSet { onStateChanged?() }
    }
    var isDesktop: Bool { state == .desktop }
    var presentationFrame: CGRect? { window?.frame }
    var onStateChanged: (() -> Void)?
    var onSuspendDesktop: (() -> Void)?
    var onRestoreDesktop: ((_ restoreFocus: Bool) -> Void)?

    private var material: SnowfieldMaterial?
    private var window: SnowfieldWindow?
    private var exitRequested = false
    private var permissionReturnStartedAt: TimeInterval?

    var awaitingCameraPermission: Bool { window?.air.awaitingPermission == true }
    func becameActive() {
        permissionReturnStartedAt = nil
        window?.air.becameActive()
    }

    func recoverAfterCameraPermission(isAppActive: Bool, now: TimeInterval) {
        guard let window, !isAppActive, !window.air.waitingForCameraConsent else {
            permissionReturnStartedAt = nil
            return
        }
        // macOS may close the prompt without reactivating SnowWord. Give
        // activation a chance before restoring the paused desktop underneath.
        let startedAt = permissionReturnStartedAt ?? now
        permissionReturnStartedAt = startedAt
        if now - startedAt >= 1 { dismiss() }
    }
    func mouseDidTakeOver() { window?.air.mouseDidTakeOver() }

    func enter(on screen: NSScreen, devMode: Bool = false) throws {
        guard isDesktop else { return }
        let material = try self.material ?? SnowfieldMaterial()
        self.material = material
        let window = try SnowfieldWindow(screen: screen, material: material, devMode: devMode)
        self.window = window
        window.onExit = { [weak self] in self?.exit() }
        state = .entering
        onSuspendDesktop?()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        animate(duration: 0.24, changes: {
            window.animator().alphaValue = 1
        }, completion: { [weak self, weak window] in
            guard let self, let window, self.window === window, self.state == .entering else { return }
            self.animate(duration: 0.28, changes: {
                window.field.animator().alphaValue = 1
            }, completion: { [weak self, weak window] in
                guard let self, let window, self.window === window, self.state == .entering else { return }
                self.state = .snowfield
                if self.exitRequested { self.exit() }
                else { window.setInteractive(true) }
            })
        })
    }

    func exit() {
        if state == .entering {
            exitRequested = true
            return
        }
        guard state == .snowfield, let window else { return }
        state = .exiting
        window.setInteractive(false)
        animate(duration: 0.22, changes: {
            window.field.animator().alphaValue = 0
        }, completion: { [weak self, weak window] in
            guard let self, let window, self.window === window else { return }
            self.animate(duration: 0.24, changes: {
                window.animator().alphaValue = 0
            }, completion: { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                self.dismiss(restoreFocus: NSApp.isActive)
            })
        })
    }

    /// Used when switching away, locking the screen, or removing the display mid-transition.
    func dismiss(restoreFocus: Bool = false) {
        guard let window else { return }
        self.window = nil
        exitRequested = false
        permissionReturnStartedAt = nil
        window.setInteractive(false)
        window.canvas.tearDown()
        window.orderOut(nil)
        window.close()
        state = .desktop
        onRestoreDesktop?(restoreFocus)
    }

    private func animate(duration: TimeInterval, changes: () -> Void, completion: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            changes()
        } completionHandler: {
            completion()
        }
    }
}

enum SnowfieldCopy {
    private static let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
    static let enter = chinese ? "进入雪原" : "Enter Snowfield"
    static let back = chinese ? "返回雪景" : "Return to Snowscape"
    static let smooth = chinese ? "抚平雪地" : "Smooth Snow"
    static let unavailable = chinese ? "暂时无法打开雪原" : "Snowfield is unavailable"
}

final class SnowfieldWindow: NSWindow {
    let canvas: SnowfieldCanvas
    let air: AirInputView
    let field: NSView
    private let back = NSButton()
    private let smooth = NSButton(title: SnowfieldCopy.smooth, target: nil, action: nil)
    var onExit: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(screen: NSScreen, material: SnowfieldMaterial, devMode: Bool = false) throws {
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        canvas = try SnowfieldCanvas(frame: bounds, material: material)
        air = AirInputView(canvas: canvas, top: screen.safeAreaInsets.top + 22, devMode: devMode)
        field = NSView(frame: bounds)
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = true
        acceptsMouseMovedEvents = true
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSAppearance(named: .aqua)
        backgroundColor = NSColor(srgbRed: 0.929, green: 0.95, blue: 0.97, alpha: 1)
        alphaValue = 0
        title = "Snowfield"

        let root = NSView(frame: bounds)
        root.wantsLayer = true
        contentView = root
        field.wantsLayer = true
        field.autoresizingMask = [.width, .height]
        field.alphaValue = 0
        root.addSubview(field)
        canvas.autoresizingMask = [.width, .height]
        air.backdrop.frame = bounds
        field.addSubview(air.backdrop)
        field.addSubview(canvas)

        let top = screen.safeAreaInsets.top + 22
        back.title = ""
        back.setAccessibilityLabel(SnowfieldCopy.back)
        back.toolTip = "\(SnowfieldCopy.back) (Esc)"
        let backGlass = addControl(back, image: Self.backIcon(), action: #selector(leaveSnowfield))
        let smoothIcon = NSImage(systemSymbolName: "wind", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        let smoothGlass = addControl(smooth, image: smoothIcon, action: #selector(smoothSnow))
        NSLayoutConstraint.activate([
            backGlass.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 24),
            backGlass.topAnchor.constraint(equalTo: field.topAnchor, constant: top),
            smoothGlass.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -24),
            smoothGlass.topAnchor.constraint(equalTo: field.topAnchor, constant: top)
        ])
        field.addSubview(air)
        air.placeCameraControl(before: smoothGlass)
        setInteractive(false)
    }

    private static func backIcon() -> NSImage {
        let arrow = NSImage(systemSymbolName: "arrow.left", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        let image = NSImage(size: NSSize(width: 49, height: 17), flipped: false) { _ in
            arrow?.draw(in: CGRect(x: 0, y: 2, width: 14, height: 13))
            let key = CGRect(x: 21, y: 0.7, width: 27, height: 15.6)
            let border = NSBezierPath(roundedRect: key, xRadius: 3.5, yRadius: 3.5)
            NSColor.black.withAlphaComponent(0.58).setStroke()
            border.lineWidth = 0.8
            border.stroke()
            let letters = NSAttributedString(string: "esc", attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .medium),
                .foregroundColor: NSColor.black
            ])
            let size = letters.size()
            letters.draw(at: CGPoint(x: key.midX - size.width / 2, y: key.midY - size.height / 2))
            return true
        }
        image.isTemplate = true
        return image
    }

    private func addControl(_ button: NSButton, image: NSImage?, action: Selector) -> FrostedCapsule {
        let glass = FrostedCapsule()
        button.image = image
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
        button.imageHugsTitle = true
        button.font = .systemFont(ofSize: 13, weight: .medium)
        button.contentTintColor = NSColor(srgbRed: 0.23, green: 0.32, blue: 0.41, alpha: 1)
        button.isBordered = false
        button.target = self
        button.action = action
        glass.translatesAutoresizingMaskIntoConstraints = false
        button.translatesAutoresizingMaskIntoConstraints = false
        field.addSubview(glass)
        glass.addSubview(button)
        NSLayoutConstraint.activate([
            glass.heightAnchor.constraint(equalToConstant: 36),
            button.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            button.topAnchor.constraint(equalTo: glass.topAnchor),
            button.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            glass.widthAnchor.constraint(equalToConstant: button.intrinsicContentSize.width + 28)
        ])
        return glass
    }

    func setInteractive(_ enabled: Bool) {
        air.setInteractive(enabled)
        canvas.acceptsStrokes = enabled
        back.isEnabled = enabled
        smooth.isEnabled = enabled
    }

#if DEBUG
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let success = super.makeFirstResponder(responder)
        if success, firstResponder is NSText { air.releaseSpace() }
        return success
    }
#endif

    override func resignKey() {
        canvas.receive(.ended(nil))
        air.breakStroke()
        super.resignKey()
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
             .rightMouseDown, .rightMouseDragged, .rightMouseUp,
             .otherMouseDown, .otherMouseDragged, .otherMouseUp, .scrollWheel:
            air.mouseDidTakeOver()
        default:
            break
        }
#if DEBUG
        if air.handleSpace(event) { return }
        if event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "g",
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).isSuperset(of: [.command,.shift]) {
            air.toggleDebug()
            return
        }
#endif
        if event.type == .keyDown, event.keyCode == 53 {
            onExit?()
            return
        }
        super.sendEvent(event)
    }

    @objc private func leaveSnowfield() { onExit?() }
    @objc private func smoothSnow() {
        air.breakStroke()
        canvas.smoothSnow()
    }
}
