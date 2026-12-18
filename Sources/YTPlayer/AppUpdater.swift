import Foundation
import Observation
import Sparkle

/// Owns Sparkle's standard updater; it exists only when `UpdaterRules.decide` says so, and no Sparkle object is made before `start()`.
@MainActor @Observable
final class AppUpdater: NSObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    private(set) var isAvailable: Bool
    private(set) var canCheckForUpdates = false

    @ObservationIgnored private let model: PlayerModel
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    @ObservationIgnored private var sessionShown = false { didSet { publishWindowState() } }
    @ObservationIgnored private var alertShown = false { didSet { publishWindowState() } }

    init(model: PlayerModel) {
        self.model = model
        isAvailable = Self.decision(for: model) == .start
        super.init()
    }

    func start() {
        switch Self.decision(for: model) {
        case .skip(let reason):
            Log.event(UpdaterRules.skipLine(reason))
        case .start:
            let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
            do {
                try controller.updater.start()
            } catch {
                Log.event(UpdaterRules.startFailedLine(error as NSError))
                isAvailable = false
                return
            }
            self.controller = controller
            canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                Task { @MainActor in self?.canCheckForUpdates = updater.canCheckForUpdates }
            }
            Log.event("updater started")
        }
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    private static func decision(for model: PlayerModel) -> UpdaterRules.Decision {
        UpdaterRules.decide(smokeTest: model.smokeTest, feedURL: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL"))
    }

    private func publishWindowState() {
        model.sparkleWindowShown = sessionShown || alertShown
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        Log.event(UpdaterRules.cycleLine(error as NSError?))
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if handleShowingUpdate { sessionShown = true }
    }

    func standardUserDriverWillFinishUpdateSession() {
        sessionShown = false
    }

    func standardUserDriverWillShowModalAlert() {
        alertShown = true
    }

    func standardUserDriverDidShowModalAlert() {
        alertShown = false
    }
}
