import AppKit
import Carbon.HIToolbox
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: StealthPanel?
    private var statusItem: NSStatusItem?
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var eventHandlerRef: EventHandlerRef?
    private let store = TranscriptStore()

    private var toggleVisibilityMenuItem: NSMenuItem?
    private var toggleCaptureMenuItem: NSMenuItem?
    private var toggleGhostMenuItem: NSMenuItem?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStoreCallbacks()
        setupPanel()
        setupStatusBar()
        registerGlobalHotKeys()
        verifyStealthState()

        showOverlay()
    }

    func applicationWillTerminate(_ notification: Notification) {
        for ref in hotKeyRefs {
            if let ref { UnregisterEventHotKey(ref) }
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    // MARK: - Setup

    private func setupStoreCallbacks() {
        store.onClickThroughChanged = { [weak self] enabled in
            self?.panel?.ignoresMouseEvents = enabled
            self?.toggleGhostMenuItem?.state = enabled ? .on : .off
            self?.store.statusMessage = enabled ? "Ghost click-through ON (⌘⇧G to disable)" : (self?.store.isCapturing == true ? "Listening" : "Ready — Hidden from screen share")
        }

        store.onToggleVisibilityRequested = { [weak self] in
            self?.toggleOverlay()
        }

        store.onVerifyStealthRequested = { [weak self] in
            self?.verifyStealthState(announce: true)
        }

        store.onQuitRequested = { [weak self] in
            self?.menuQuit()
        }

        store.onToggleExpandRequested = { [weak self] in
            self?.toggleExpandSize()
        }
    }

    private func setupPanel() {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = min(1080, max(760, screenFrame.width * 0.72))
        let height: CGFloat = min(620, max(440, screenFrame.height * 0.68))
        let origin = NSPoint(
            x: screenFrame.midX - width / 2,
            y: screenFrame.midY - height / 2
        )

        let stealthPanel = StealthPanel(contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)))
        let hud = HUDView(store: store) { [weak stealthPanel] wantsKeyFocus in
            stealthPanel?.allowsKeyFocus = wantsKeyFocus
            if wantsKeyFocus {
                stealthPanel?.makeKey()
            }
        }
        let hostingView = StealthHostingView(rootView: hud)
        hostingView.autoresizingMask = [.width, .height]
        stealthPanel.contentView = hostingView
        stealthPanel.enforceStealthAttributes()

        self.panel = stealthPanel
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "eye.slash.fill", accessibilityDescription: "HideMe Stealth Transcript")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()

        let showItem = NSMenuItem(title: "Hide Overlay", action: #selector(menuToggleOverlay), keyEquivalent: "h")
        showItem.keyEquivalentModifierMask = [.command, .shift]
        showItem.target = self
        menu.addItem(showItem)
        self.toggleVisibilityMenuItem = showItem

        let captureItem = NSMenuItem(title: "Start Listening", action: #selector(menuToggleCapture), keyEquivalent: "t")
        captureItem.keyEquivalentModifierMask = [.command, .shift]
        captureItem.target = self
        menu.addItem(captureItem)
        self.toggleCaptureMenuItem = captureItem

        let answerItem = NSMenuItem(title: "Answer Latest Question", action: #selector(menuAnswerLatest), keyEquivalent: "a")
        answerItem.keyEquivalentModifierMask = [.command, .shift]
        answerItem.target = self
        menu.addItem(answerItem)

        let ghostItem = NSMenuItem(title: "Ghost Click-Through", action: #selector(menuToggleGhost), keyEquivalent: "g")
        ghostItem.keyEquivalentModifierMask = [.command, .shift]
        ghostItem.target = self
        menu.addItem(ghostItem)
        self.toggleGhostMenuItem = ghostItem

        menu.addItem(.separator())

        let verifyItem = NSMenuItem(title: "Verify Screen-Share Stealth", action: #selector(menuVerifyStealth), keyEquivalent: "")
        verifyItem.target = self
        menu.addItem(verifyItem)

        let copyItem = NSMenuItem(title: "Copy Transcript", action: #selector(menuCopyTranscript), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit HideMe", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    // MARK: - Actions

    @objc private func menuToggleOverlay() {
        toggleOverlay()
    }

    @objc private func menuToggleCapture() {
        store.toggleCapture()
        updateMenuLabels()
    }

    @objc private func menuAnswerLatest() {
        if !store.isOverlayVisible {
            showOverlay()
        }
        store.answerLatestFromTranscript()
    }

    @objc private func menuToggleGhost() {
        store.isClickThrough.toggle()
        updateMenuLabels()
    }

    @objc private func menuVerifyStealth() {
        verifyStealthState(announce: true)
    }

    @objc private func menuCopyTranscript() {
        store.copyAllToClipboard()
    }

    @objc private func menuQuit() {
        Task {
            await store.stopCapture()
            NSApp.terminate(nil)
        }
    }

    private func toggleOverlay() {
        if store.isOverlayVisible {
            hideOverlay()
        } else {
            showOverlay()
        }
    }

    private func showOverlay() {
        guard let panel else { return }
        panel.enforceStealthAttributes()
        panel.orderFrontRegardless()
        store.isOverlayVisible = true
        verifyStealthState()
        updateMenuLabels()
    }

    private func hideOverlay() {
        panel?.orderOut(nil)
        store.isOverlayVisible = false
        updateMenuLabels()
    }

    private func toggleExpandSize() {
        guard let panel else { return }
        let screenFrame = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        store.isExpanded.toggle()

        let targetWidth: CGFloat
        let targetHeight: CGFloat
        if store.isExpanded {
            targetWidth = min(screenFrame.width - 40, 1400)
            targetHeight = min(screenFrame.height - 40, 860)
        } else {
            targetWidth = min(1080, max(760, screenFrame.width * 0.72))
            targetHeight = min(620, max(440, screenFrame.height * 0.68))
        }

        let targetFrame = NSRect(
            x: screenFrame.midX - targetWidth / 2,
            y: screenFrame.midY - targetHeight / 2,
            width: targetWidth,
            height: targetHeight
        )
        panel.setFrame(targetFrame, display: true, animate: true)
    }

    private func updateMenuLabels() {
        toggleVisibilityMenuItem?.title = store.isOverlayVisible ? "Hide Overlay" : "Show Overlay"
        toggleCaptureMenuItem?.title = store.isCapturing ? "Stop Listening" : "Start Listening"
        toggleGhostMenuItem?.state = store.isClickThrough ? .on : .off
    }

    private func verifyStealthState(announce: Bool = false) {
        panel?.enforceStealthAttributes()
        let status = StealthVerifier.inspect(panel: panel)
        store.stealthStatus = status

        if announce {
            if status.isFullyStealth {
                let stateText = status.windowServerSharingState.map { "WindowServer sharingState=\($0)" } ?? "sharingType=.none"
                store.statusMessage = "Verified stealth: \(stateText) • Hidden from screen share"
            } else {
                store.errorMessage = "Stealth check incomplete (sharingTypeNone=\(status.sharingTypeNone), nonActivating=\(status.nonActivatingPanel), accessory=\(status.accessoryAppPolicy))"
            }
        }
    }

    // MARK: - Global Carbon Hotkeys (⌘⇧H, ⌘⇧T, ⌘⇧G)

    private func registerGlobalHotKeys() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }

                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    switch hotKeyID.id {
                    case 1: delegate.toggleOverlay()
                    case 2:
                        delegate.store.toggleCapture()
                        delegate.updateMenuLabels()
                    case 3:
                        delegate.store.isClickThrough.toggle()
                        delegate.updateMenuLabels()
                    case 4:
                        if !delegate.store.isOverlayVisible {
                            delegate.showOverlay()
                        }
                        delegate.store.answerLatestFromTranscript()
                    default: break
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )

        let signature: OSType = 0x484D4521 // 'HME!'
        let modifiers = UInt32(cmdKey | shiftKey)

        let bindings: [(UInt32, UInt32)] = [
            (1, UInt32(kVK_ANSI_H)), // ⌘⇧H Toggle Overlay
            (2, UInt32(kVK_ANSI_T)), // ⌘⇧T Toggle Listening
            (3, UInt32(kVK_ANSI_G)), // ⌘⇧G Toggle Ghost Click-Through
            (4, UInt32(kVK_ANSI_A))  // ⌘⇧A Answer Latest Question
        ]

        for (id, keyCode) in bindings {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: signature, id: id)
            RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
            hotKeyRefs.append(ref)
        }
    }
}
