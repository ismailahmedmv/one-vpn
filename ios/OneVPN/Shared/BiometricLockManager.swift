import Foundation
import LocalAuthentication
import Observation

@MainActor
@Observable
final class BiometricLockManager {
    private(set) var isLocked = false
    private(set) var lastError: String?

    func lockIfEnabled(_ enabled: Bool) {
        if enabled {
            isLocked = true
        } else {
            isLocked = false
            lastError = nil
        }
    }

    func unlock() {
        lastError = nil
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // If device has no passcode/biometrics enrolled, don't permanently trap the user.
            isLocked = false
            lastError = error?.localizedDescription
            return
        }

        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "Unlock One VPN settings and imported profiles."
        ) { [weak self] success, authError in
            Task { @MainActor in
                guard let self else { return }
                if success {
                    self.isLocked = false
                    self.lastError = nil
                } else if let authError {
                    self.lastError = authError.localizedDescription
                }
            }
        }
    }
}
