import Cocoa
import Defaults

/// Opens and closes macOS 27's own menu bar overflow, the « button.
///
/// There is no API for this, so it presses the button through Accessibility, which needs the
/// user's permission. From macOS 27.3 that is only asked for the process drawing the menu bar.
/// The identifiers are undocumented; if they change, nothing is pressed.
final class SystemOverflow {
    static let shared = SystemOverflow()

    static var isSupported: Bool {
        if #available(macOS 27.0, *) {
            return true
        }
        return false
    }

    private static let agentIdentifier = "com.apple.MenuBarAgent"
    private static let collapsedIdentifier = "menu-bar-overflow-indicator"
    private static let expandedIdentifier = "menu-bar-overflow-indicator-expanded"

    /// Time macOS gets to lay out the menu bar after Dozer's icon changed its length
    private static let layoutDelay: TimeInterval = 0.5
    /// Time macOS gets to open or close the overflow before the result is checked
    private static let pressDelay: TimeInterval = 0.3

    // Accessibility calls block, and some are answered by Dozer's own main thread
    private let queue = DispatchQueue(label: "com.mortennn.Dozer.SystemOverflow", qos: .userInitiated)
    /// Only used on the main thread. A newer request replaces the ones before it.
    private var pendingRequest: DispatchWorkItem?

    private var isEnabled: Bool {
        SystemOverflow.isSupported && Defaults[.expandOverflowEnabled]
    }

    /// Returns whether Dozer may press the button. With `prompt`, macOS asks the user if not.
    @discardableResult
    static func checkPermission(prompt: Bool) -> Bool {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = agentIdentifier
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Opens the overflow, if there still is one once the shown icons are laid out
    func expand() {
        request(expanded: true, after: SystemOverflow.layoutDelay) {}
    }

    /// Closes the overflow, then calls `completion` on the main thread. It is called right away
    /// if the feature is off, and not at all if another request replaces this one.
    func collapse(completion: @escaping () -> Void) {
        request(expanded: false, after: 0, completion: completion)
    }

    private func request(expanded: Bool, after delay: TimeInterval, completion: @escaping () -> Void) {
        pendingRequest?.cancel()
        pendingRequest = nil
        guard isEnabled else {
            completion()
            return
        }
        guard SystemOverflow.checkPermission(prompt: false) else {
            NSLog("Dozer: no permission to open or close the macOS overflow")
            completion()
            return
        }

        var request: DispatchWorkItem?
        request = DispatchWorkItem { [weak self] in
            self?.press(expanded: expanded)
            DispatchQueue.main.async {
                if request?.isCancelled == false {
                    completion()
                }
                request = nil
            }
        }
        pendingRequest = request
        if let request {
            queue.asyncAfter(deadline: .now() + delay, execute: request)
        }
    }

    // MARK: Accessibility, only called on `queue`

    /// Brings the overflow into the wanted state, one button at a time.
    ///
    /// macOS can list the same button twice. Pressing both would open the overflow and close it
    /// again, so this looks at the buttons again after each press.
    private func press(expanded: Bool) {
        let unwanted = expanded ? SystemOverflow.collapsedIdentifier : SystemOverflow.expandedIdentifier
        var buttons = overflowButtons()
        for index in buttons.indices {
            guard index < buttons.count, buttons[index].identifier == unwanted else {
                continue
            }
            let result = AXUIElementPerformAction(buttons[index].element, kAXPressAction as CFString)
            if result != .success {
                NSLog("Dozer: could not press the macOS overflow button, error \(result.rawValue)")
            }
            Thread.sleep(forTimeInterval: SystemOverflow.pressDelay)
            buttons = overflowButtons()
        }
    }

    private func overflowButtons() -> [(element: AXUIElement, identifier: String)] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: SystemOverflow.agentIdentifier).first else {
            return []
        }
        let root = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)

        var found: [(element: AXUIElement, identifier: String)] = []
        var level = children(of: root)
        for _ in 0..<6 {
            var next: [AXUIElement] = []
            for element in level {
                let identifier = attribute(kAXIdentifierAttribute, of: element) as? String
                if let identifier, [SystemOverflow.collapsedIdentifier, SystemOverflow.expandedIdentifier].contains(identifier) {
                    found.append((element, identifier))
                } else {
                    next += children(of: element)
                }
            }
            level = next
        }
        return found
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }

    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }
}
