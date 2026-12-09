import AppKit
import SwiftUI

final class StatusPanel: NSObject, NSPopoverDelegate {
    struct State: Equatable {
        var desktop = true
        var snowfield = false
        var canEnterSnowfield = true
        var overlayVisible = true
        var inputVisible = false
        var canToggleInput = false
        var snowfall = true
        var canClearSnow = true
        var canSetUpDockSnow = false
#if DEBUG
        var developer = false
        var simulatesDock = false
#endif
    }

    enum Action {
        case desktop, snowfield, overlay, input, snowfall, clearSnow, dockAccess, about, quit
#if DEBUG
        case showDevPanel, reset, introduction, example, fillShelf, simulateDock
#endif
    }

    final class Model: ObservableObject {
        @Published var state = State()
        var invoke: ((Action) -> Void)?
    }

    private let model = Model()
    var onAction: ((Action) -> Void)?
    private weak var anchor: NSStatusBarButton?
    private lazy var popover: NSPopover = {
        let panel = NSPopover()
        panel.behavior = .transient
        panel.delegate = self
        model.invoke = { [weak self] action in self?.invoke(action) }
        let host = NSHostingController(rootView: StatusPanelContent(model: model))
        host.sizingOptions = .preferredContentSize
        panel.contentViewController = host
        return panel
    }()

    var isShown: Bool { anchor != nil && popover.isShown }

    func update(_ state: State) {
        if model.state != state { model.state = state }
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            close()
        } else {
            anchor = button
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            focusIfShown()
            button.highlight(true)
        }
    }

    func focusIfShown() {
        guard isShown, NSApp.isActive else { return }
        popover.contentViewController?.view.window?.makeKey()
    }

    func close() {
        if isShown { popover.performClose(nil) }
    }

    func dismissOnOutsidePress(at point: CGPoint) {
        guard let anchor, popover.isShown else { return }
        if popover.contentViewController?.view.window?.frame.contains(point) == true { return }
        let anchorFrame = anchor.window?.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        if anchorFrame?.contains(point) == true { return }
        close()
    }

    func popoverDidShow(_ notification: Notification) {
        // The backing window can arrive after the status-button action.
        focusIfShown()
    }

    private func invoke(_ action: Action) {
        switch action {
        case .overlay, .input, .snowfall:
            break
#if DEBUG
        case .simulateDock:
            break
#endif
        default:
            close()
        }
        onAction?(action)
    }

    func popoverDidClose(_ notification: Notification) {
        anchor?.highlight(false)
        anchor = nil
    }
}

private struct StatusPanelContent: View {
    @ObservedObject var model: StatusPanel.Model
#if DEBUG
    @State private var showsDeveloper = false
#endif

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("SnowWord", systemImage: "snowflake")
                .font(.system(size: 15, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.primary)
                .padding(.horizontal, 5)

            HStack(spacing: 6) {
                mode("Snowscape", icon: "mountain.2", selected: model.state.desktop,
                     action: .desktop)
                    .disabled(!model.state.desktop && !model.state.snowfield)
                mode("Snowfield", icon: "hand.draw", selected: model.state.snowfield,
                     action: .snowfield)
                    .disabled(!model.state.snowfield && !model.state.canEnterSnowfield)
            }
            Divider()

            VStack(spacing: 3) {
                setting("Desktop Overlay", icon: "macwindow", on: model.state.overlayVisible, action: .overlay)
                    .disabled(!model.state.desktop)
                setting("Word Input", icon: "keyboard", on: model.state.inputVisible, action: .input)
                    .disabled(!model.state.canToggleInput)
                setting("Snowfall", icon: "snowflake", on: model.state.snowfall, action: .snowfall)
                    .disabled(!model.state.desktop)
                row("Clear Snow", icon: "wind", action: .clearSnow)
                    .disabled(!model.state.canClearSnow)
                if model.state.canSetUpDockSnow {
                    row("Set Up Dock Snow", icon: "dock.rectangle", action: .dockAccess)
                }
            }
#if DEBUG
            if model.state.developer {
                Divider()
                DisclosureGroup(isExpanded: $showsDeveloper) {
                    VStack(spacing: 2) {
                        row("Show Test Panel", icon: "slider.horizontal.3", action: .showDevPanel)
                        row("First Launch Preview", icon: "sparkles", action: .introduction)
                        row("Load Example", icon: "textformat", action: .example)
                        row("Fill Shelf with Snow", icon: "tray.and.arrow.down", action: .fillShelf)
                        setting("Simulate Narrow Dock", icon: "dock.rectangle",
                                on: model.state.simulatesDock, action: .simulateDock)
                        row("Reset Scene", icon: "arrow.counterclockwise", action: .reset)
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Developer").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                .disabled(!model.state.desktop)
                .padding(.horizontal, 5)
            }
#endif
            Divider()
            VStack(spacing: 2) {
                row("About", icon: "info.circle", action: .about)
                    .disabled(!model.state.desktop)
                row("Quit SnowWord", icon: "power", action: .quit)
            }
        }
        .font(.system(size: 13))
        .padding(12)
        .frame(width: 298)
        .background {
            PopoverEdgeFrost()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func mode(_ title: LocalizedStringKey, icon: String, selected: Bool,
                      action: StatusPanel.Action) -> some View {
        Button {
            if !selected { model.invoke?(action) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(selected ? Color.primary : .secondary)
                    .frame(width: 17)
                Text(title)
                    .fontWeight(selected ? .semibold : .medium)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 6)
        }
        .buttonStyle(StatusRowStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func setting(_ title: LocalizedStringKey, icon: String, on: Bool,
                         action: StatusPanel.Action) -> some View {
        HStack {
            label(title, icon: icon).accessibilityHidden(true)
            Spacer(minLength: 12)
            Toggle(title, isOn: Binding(get: { on }, set: { if $0 != on { model.invoke?(action) } }))
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(.accentColor)
                .controlSize(.small)
        }
        .padding(.horizontal, 5)
        .frame(minHeight: 26)
    }

    private func row(_ title: LocalizedStringKey, icon: String, action: StatusPanel.Action) -> some View {
        Button { model.invoke?(action) } label: {
            label(title, icon: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(StatusRowStyle())
    }

    private func label(_ title: LocalizedStringKey, icon: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 17)
                .accessibilityHidden(true)
        }
    }
}

private struct StatusRowStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        StatusRow(configuration: configuration, selected: selected)
    }

    private struct StatusRow: View {
        let configuration: ButtonStyle.Configuration
        let selected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 5)
                .frame(minHeight: 26)
                .background(fill, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.42)
                .onHover { hovered = $0 }
        }

        private var fill: Color {
            if selected { return .accentColor.opacity(0.14) }
            if isEnabled && configuration.isPressed { return .primary.opacity(0.13) }
            if isEnabled && hovered { return .primary.opacity(0.07) }
            return .clear
        }
    }
}
