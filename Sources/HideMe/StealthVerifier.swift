import AppKit
import CoreGraphics

@MainActor
enum StealthVerifier {
    static func inspect(panel: StealthPanel?) -> StealthStatus {
        var status = StealthStatus()
        status.accessoryAppPolicy = (NSApp.activationPolicy() == .accessory)

        guard let panel else {
            return status
        }

        status.sharingTypeNone = (panel.sharingType == .none)
        status.nonActivatingPanel = panel.styleMask.contains(.nonactivatingPanel)

        let windowNumber = panel.windowNumber
        if windowNumber > 0,
           let windowList = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowNumber)) as? [[String: Any]],
           let info = windowList.first,
           let sharingState = info[kCGWindowSharingState as String] as? Int {
            status.windowServerSharingState = sharingState
        }

        return status
    }
}
