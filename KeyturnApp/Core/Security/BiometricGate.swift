import Foundation
import LocalAuthentication

/// Fail-closed biometric authorization gate (Face ID / Touch ID).
/// On real hardware, always requires device owner verification before signing.
public enum BiometricGate {
    public static func authenticate(
        reason: String,
        onSuccess: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (String?) -> Void = { _ in }
    ) {
        let context = LAContext()
        var error: NSError?
        let canBio = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)

        if canBio {
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, evalError in
                Task { @MainActor in
                    if success {
                        onSuccess()
                    } else {
                        onFailure(evalError?.localizedDescription)
                    }
                }
            }
            return
        }

        // Fallback to device passcode when biometrics are unavailable
        var passcodeError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &passcodeError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, evalError in
                Task { @MainActor in
                    if success {
                        onSuccess()
                    } else {
                        onFailure(evalError?.localizedDescription)
                    }
                }
            }
            return
        }

        #if targetEnvironment(simulator)
        Task { @MainActor in onSuccess() }
        #else
        Task { @MainActor in
            onFailure(error?.localizedDescription ?? "Biometric authentication unavailable")
        }
        #endif
    }
}
