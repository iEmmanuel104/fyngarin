import AppKit
import Combine
import FyngarinCore

/// Everything the UI needs from one processed frame.
struct FrameSnapshot {
    var screenCursor: Point2?
    var pinchStrength = 0.0
    var state: InteractionState = .idle
    var lighting: LightingState = .normal
    var meanLuma = 0.0
    var enhanced = false
    var edgeLightOn = false
    var fps = 0.0
    var analysedFPS = 0.0
    var trackerMs = 0.0
    var pipelineMs = 0.0
    var captureLatencyMs = 0.0
    var hands: [HandPose] = []
    var image: CGImage?
    var paused = false
    var calibrating = false
}

/// Observable state shared by the menu, settings window and onboarding. Main thread only.
final class AppModel: ObservableObject {
    @Published var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            onSettingsChanged?(oldValue, settings)
        }
    }

    // Live status
    @Published var snapshot = FrameSnapshot()
    @Published var cameraAuthorized = false
    @Published var accessibilityTrusted = false
    @Published var cameraError: String?
    @Published var cameraProfile: CameraProfile?
    @Published var cameras: [CameraInfo] = []
    @Published var displays: [DisplayProfile] = []
    @Published var activeDisplay: DisplayProfile?
    @Published var videoEffectWarnings: [VideoEffectWarning] = []
    @Published var paused = false
    @Published var suspendedReason: String?
    @Published var frontmostAppName: String?
    @Published var frontmostBundleID: String?
    /// Last recognized gesture or command, for the live tester and onboarding practice.
    @Published var lastActivity: String = ""
    @Published var activityLog: [ActivityEvent] = []
    @Published var calibrating = false

    var onSettingsChanged: ((AppSettings, AppSettings) -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
    }

    var handVisible: Bool { snapshot.screenCursor != nil }

    var hasCalibration: Bool {
        guard let camera = cameraProfile?.id, let display = activeDisplay?.uuid else { return false }
        return settings.calibrations[calibrationKey(cameraID: camera, displayUUID: display)] != nil
    }

    func record(_ kind: ActivityEvent.Kind, _ text: String) {
        lastActivity = text
        activityLog.append(ActivityEvent(kind: kind, text: text, date: Date()))
        if activityLog.count > 50 { activityLog.removeFirst(activityLog.count - 50) }
    }
}

struct ActivityEvent: Identifiable, Equatable {
    enum Kind: Equatable { case tap, rightClick, drag, scroll, zoom, swipe, palm, fist, pause, voice, other }
    let id = UUID()
    let kind: Kind
    let text: String
    let date: Date
}
