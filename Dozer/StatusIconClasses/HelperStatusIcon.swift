/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

import Cocoa
import Defaults

private struct StatusIconLength {
    static var show: CGFloat {
        Defaults[.buttonPadding]
    }

    /// Lengths to try when hiding, best first.
    ///
    /// Up to macOS 26 any huge length pushes the icons to the left off screen. macOS 27 drops
    /// an item from the layout when it is wider than about half the screen, and then hides
    /// nothing. Just below that limit, the item and everything left of it go into the
    /// system's own overflow («) instead. The limit is undocumented (measured on 27.3.1), so
    /// `hide()` checks the result and moves on to the next length if it was not hidden.
    static var hideCandidates: [CGFloat] {
        guard #available(macOS 27.0, *) else {
            return [10_000]
        }
        let narrowestScreen = NSScreen.screens.map(\.frame.width).min() ?? 1440
        return [0.48, 0.44, 0.4, 0.35, 0.3].map { (narrowestScreen * $0).rounded(.down) }
    }
}

class HelperstatusIcon {
    var type: StatusIconType

    let statusIcon: NSStatusItem = NSStatusBar.system.statusItem(withLength: StatusIconLength.show)

    private(set) var isHidden = false
    private var pendingHideCheck: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?

    init() {
        type = .normal
        statusIcon.length = StatusIconLength.show

        guard let statusIconButton = statusIcon.button else {
            fatalError("helper status item button failed")
        }

        statusIconButton.target = self
        statusIconButton.action = #selector(statusIconClicked(_:))
        setIcon()
        statusIconButton.sendAction(on: [.leftMouseDown, .rightMouseDown])

        // The usable length depends on the screens
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isHidden else {
                return
            }
            self.hide()
        }
    }

    deinit {
        pendingHideCheck?.cancel()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        print("status item has been deallocated")
    }

    func show() {
        pendingHideCheck?.cancel()
        isHidden = false
        statusIcon.length = StatusIconLength.show
    }

    func hide() {
        isHidden = true
        hide(tryingLengths: StatusIconLength.hideCandidates[...])
    }

    private func hide(tryingLengths lengths: ArraySlice<CGFloat>) {
        pendingHideCheck?.cancel()
        guard let length = lengths.first else {
            NSLog("Dozer: macOS did not hide the menu bar icons at any length")
            show()
            return
        }
        statusIcon.length = length

        guard #available(macOS 27.0, *) else {
            return
        }
        let check = DispatchWorkItem { [weak self] in
            guard let self, self.isHidden else {
                return
            }
            // Once in the overflow the item is occluded. If it is still visible, macOS either
            // dropped it from the layout or found room for it.
            if self.statusIcon.button?.window?.occlusionState.contains(.visible) == true {
                self.hide(tryingLengths: lengths.dropFirst())
            }
        }
        pendingHideCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: check)
    }

    func toggle() {
        if isShown {
            hide()
        } else {
            show()
        }
    }

    func setIcon() {
        guard let statusIconButton = statusIcon.button else {
            fatalError("helper status item button failed")
        }
        statusIconButton.image = Icons().helperstatusIcon
        statusIconButton.image!.isTemplate = true
    }

    func setSize() {
        if !isHidden {
            statusIcon.length = StatusIconLength.show
        }
        guard let statusIconButton = statusIcon.button else {
            fatalError("helper status item button failed")
        }
        let image = statusIconButton.image
        var size = DozerIcons.shared.iconFontSize
        if self.type == .remove {
            size /= 2
        }
        image?.size = NSSize(width: size, height: size)
        statusIconButton.image = image
    }

    func showRemoveIcons() {}

    @objc
    func statusIconClicked(_ sender: AnyObject?) {}

    var isShown: Bool {
        !isHidden
    }

    var xPositionOnScreen: CGFloat {
        guard let dozerIconFrame = statusIcon.button?.window?.frame else {
            return 0
        }
        let dozerIconXPosition = dozerIconFrame.origin.x
        return dozerIconXPosition
    }
}
