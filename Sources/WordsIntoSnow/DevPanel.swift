#if DEBUG
import AppKit

final class DevPanel: NSPanel {
    enum Action: Int {
        case reset, introduction, example, fillShelf, snowfall, narrowDock, snowfield
    }

    var onAction: ((Action) -> Void)?
    private let snowfall = NSButton(checkboxWithTitle: "Snowfall", target: nil, action: nil)
    private let narrowDock = NSButton(checkboxWithTitle: "Simulate Narrow Dock", target: nil, action: nil)

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 326, height: 190),
                   styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "SnowWord · Test Panel"
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let reset = button("Reset Scene", action: .reset)
        reset.contentTintColor = .controlAccentColor
        let introduction = button("First Launch Preview", action: .introduction)
        let setup = NSStackView(views: [reset, introduction])
        setup.distribution = .fillEqually
        setup.spacing = 8
        let example = button("Load Example", action: .example)
        let shelf = button("Fill Shelf with Snow", action: .fillShelf)
        let actions = NSStackView(views: [example, shelf])
        actions.orientation = .horizontal
        actions.distribution = .fillEqually
        actions.spacing = 8

        configure(snowfall, action: .snowfall)
        configure(narrowDock, action: .narrowDock)
        let options = NSStackView(views: [snowfall, narrowDock])
        options.orientation = .horizontal
        options.distribution = .fillEqually
        options.spacing = 8
        let divider = NSBox()
        divider.boxType = .separator

        let stack = NSStackView(views: [button(SnowfieldCopy.enter, action: .snowfield), setup, actions, divider, options])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let body = NSView()
        contentView = body
        body.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            setup.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actions.widthAnchor.constraint(equalTo: stack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            options.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        update(snowfallEnabled: true, simulatingDock: false)
    }

    func update(snowfallEnabled: Bool, simulatingDock: Bool) {
        snowfall.state = snowfallEnabled ? .on : .off
        narrowDock.state = simulatingDock ? .on : .off
    }

    func place(on screen: NSScreen) {
        let visible = screen.visibleFrame
        setFrameTopLeftPoint(CGPoint(x: max(visible.minX, visible.maxX - frame.width - 22),
                                     y: visible.maxY - 22))
    }

    private func button(_ title: String, action: Action) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        configure(button, action: action)
        return button
    }

    private func configure(_ button: NSButton, action: Action) {
        button.tag = action.rawValue
        button.target = self
        button.action = #selector(runAction(_:))
    }

    @objc private func runAction(_ sender: NSButton) {
        guard let action = Action(rawValue: sender.tag) else { return }
        onAction?(action)
    }
}
#endif
