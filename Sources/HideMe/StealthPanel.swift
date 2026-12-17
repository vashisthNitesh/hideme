import AppKit
import CoreGraphics
import SwiftUI

final class StealthHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override var mouseDownCanMoveWindow: Bool {
        false
    }
}

final class StealthPanel: NSPanel {
    var allowsKeyFocus: Bool = false

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        // Core screen-share invisibility: excludes window from WindowServer screen capture,
        // ScreenCaptureKit, Zoom/Meet/Teams screen sharing, and screenshots.
        self.sharingType = .none

        // Never activate the app or steal focus from the active meeting / browser window.
        self.becomesKeyOnlyIfNeeded = true
        self.hidesOnDeactivate = false
        self.isFloatingPanel = true
        self.level = .statusBar

        // Follow all Spaces and full-screen meeting windows without appearing in Cmd+` or Exposé.
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
            .stationary
        ]

        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        // Buttons and controls handle every click immediately; dragging is handled on the header bar.
        self.isMovableByWindowBackground = false
        self.minSize = NSSize(width: 480, height: 300)
        self.maxSize = NSSize(width: 2400, height: 1500)
        self.animationBehavior = .none
    }

    override var canBecomeKey: Bool {
        allowsKeyFocus
    }

    override var canBecomeMain: Bool {
        false
    }

    func enforceStealthAttributes() {
        if sharingType != .none {
            sharingType = .none
        }
        if level != .statusBar {
            level = .statusBar
        }
    }
}
