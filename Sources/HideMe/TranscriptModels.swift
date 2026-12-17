import Foundation

enum AudioSourceKind: String, Codable, Sendable, CaseIterable {
    case system = "SYS"
    case mic = "MIC"

    var label: String { rawValue }
}

enum SystemAudioBackend: String, CaseIterable, Identifiable, Sendable {
    case coreAudioTap = "CoreAudio Tap (No Screen Perm)"
    case screenCaptureKit = "ScreenCaptureKit"

    var id: String { rawValue }
}

struct TranscriptSegment: Identifiable, Equatable, Sendable {
    let id: UUID
    let source: AudioSourceKind
    let timestamp: Date
    let text: String

    init(id: UUID = UUID(), source: AudioSourceKind, timestamp: Date = Date(), text: String) {
        self.id = id
        self.source = source
        self.timestamp = timestamp
        self.text = text
    }

    var formattedTimestamp: String {
        Self.timeFormatter.string(from: timestamp)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

struct StealthStatus: Equatable, Sendable {
    var sharingTypeNone: Bool = false
    var nonActivatingPanel: Bool = false
    var accessoryAppPolicy: Bool = false
    var windowServerSharingState: Int? = nil

    var isFullyStealth: Bool {
        sharingTypeNone && nonActivatingPanel && accessoryAppPolicy && (windowServerSharingState == nil || windowServerSharingState == 0)
    }
}
