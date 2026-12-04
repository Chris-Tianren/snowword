import AppKit
import ApplicationServices

/// Dock geometry is opportunistic. The app falls back to NSScreen.visibleFrame
/// whenever the window server or Accessibility does not expose a usable span.
enum DockGeometry {
    static func bottomSpan(dockPID: pid_t, display: CGRect) -> CGRect? {
        let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]] ?? []
        let level = Int(CGWindowLevelForKey(.dockWindow))
        let windows = entries.compactMap { entry -> CGRect? in
            guard (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == dockPID,
                  (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == level,
                  (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0 > 0.15,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return localBottomSpan(rect, in: display)
        }
        if let span = windows.max(by: { $0.width < $1.width }) { return span }
        guard AXIsProcessTrusted() else { return nil }
        return accessibilitySpan(pid: dockPID, display: display)
    }

    static func localBottomSpan(_ window: CGRect, in display: CGRect) -> CGRect? {
        guard window.height >= 21, window.height <= min(172, display.height * 0.24),
              window.width >= max(65, window.height * 1.6),
              abs(window.maxY - display.maxY) <= 22 else { return nil }
        let clipped = display.intersection(window)
        guard !clipped.isNull, clipped.width >= 65, clipped.height >= 18 else { return nil }
        return CGRect(x: clipped.minX - display.minX, y: 0, width: clipped.width,
                      height: display.maxY - clipped.minY)
    }

    private static func accessibilitySpan(pid: pid_t, display: CGRect) -> CGRect? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.25)
        let lists = children(of: root).filter { role(of: $0) == kAXListRole }
        return lists.compactMap { list -> CGRect? in
            let frames = children(of: list).prefix(100).compactMap(frame(of:)).filter { frame in
                frame.width >= 14 && frame.width <= 220 && frame.height >= 14 && frame.height <= 220
                    && frame.intersects(display)
            }
            guard frames.count >= 2 else { return nil }
            let union = frames.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -9, dy: -8)
            return localBottomSpan(union, in: display)
        }.max(by: { $0.width < $1.width })
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }

    private static func role(of element: AXUIElement) -> String? {
        attribute(kAXRoleAttribute, of: element) as? String
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: element),
              let size = attribute(kAXSizeAttribute, of: element),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
}
