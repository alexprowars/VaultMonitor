import LocalAuthentication
import Observation

@MainActor protocol OwnerAuthentication: AnyObject {
    var touchIDAvailable: Bool { get }
    func verify(biometricsOnly: Bool, reason: String) async throws -> Bool
    func invalidate()
}

extension LAContext: OwnerAuthentication {
    var touchIDAvailable: Bool {
        canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) && biometryType == .touchID
    }

    func verify(biometricsOnly: Bool, reason: String) async throws -> Bool {
        try await evaluatePolicy(biometricsOnly ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication,
                                 localizedReason: reason)
    }
}

@MainActor @Observable
final class AppLock {
    private static let criticalKey = "touchIDForChanges"
    private(set) var protectsChanges: Bool
    private static let key = "requireTouchID"
    private let defaults: UserDefaults
    private let makeContext: () -> any OwnerAuthentication
    private var context: (any OwnerAuthentication)?
    private(set) var enabled: Bool
    private(set) var locked: Bool
    private(set) var busy = false
    var error: String?

    init(defaults: UserDefaults = .standard, makeContext: @escaping () -> any OwnerAuthentication = { LAContext() }) {
        self.makeContext = makeContext
        self.defaults = defaults
        let required = defaults.bool(forKey: Self.key)
        protectsChanges = defaults.bool(forKey: Self.criticalKey)
        enabled = required
        locked = required
    }

    var available: Bool { makeContext().touchIDAvailable }

    func setChangeProtection(_ enabled: Bool) async {
        do {
            try await verifyChange(tr("Confirm critical operations with Touch ID"), force: true)
            defaults.set(enabled, forKey: Self.criticalKey)
            protectsChanges = enabled
        } catch { self.error = error.localizedDescription }
    }

    /// Use a fresh context for each approval. Unlocking the app never authorizes a change.
    func verifyChange(_ reason: String, force: Bool = false) async throws {
        guard !locked else { throw CancellationError() }
        guard force || protectsChanges else { return }
        guard !busy else { throw Failure(tr("Wait for the previous operation to finish.")) }
        let auth = makeContext()
        guard auth.touchIDAvailable else { throw Failure(tr("Touch ID is unavailable. Check your Mac settings.")) }
        error = nil
        busy = true
        context = auth
        defer {
            auth.invalidate()
            if context === auth { context = nil; busy = false }
        }
        guard try await auth.verify(biometricsOnly: true, reason: reason),
              context === auth, !locked else { throw CancellationError() }
        try Task.checkCancellation()
    }

    func lock() {
        context?.invalidate()
        context = nil
        busy = false
        error = nil
        locked = enabled
    }

    // Enabling requires an enrolled finger. Allow the local Mac login as a fallback
    // afterwards so a missing keyboard or removed fingerprint cannot lock the owner out.
    func authenticate(setting: Bool? = nil) async {
        guard !busy, setting == nil ? locked : !locked else { return }
        let auth = makeContext()
        context = auth
        busy = true
        error = nil
        defer { if context === auth { busy = false; context = nil } }
        if setting == true && !auth.touchIDAvailable {
            error = tr("Set up Touch ID in System Settings on your Mac to enable this feature.")
            return
        }
        let reason = setting == nil ? tr("Unlock VaultMonitor") :
            setting == true ? tr("Enable VaultMonitor protection") : tr("Disable VaultMonitor protection")
        do {
            guard try await auth.verify(biometricsOnly: setting == true, reason: reason), context === auth else { return }
            if let setting {
                defaults.set(setting, forKey: Self.key)
                enabled = setting
            }
            locked = false
        } catch {
            if context === auth { self.error = error.localizedDescription }
        }
    }
}
