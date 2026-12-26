import Foundation
import LocalAuthentication

public enum BiometricAuth {
    public static func canUseBiometrics() -> Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }

    public static func authenticate(reason: String = "验证身份以解锁 UUSAY") async -> Bool {
        await withCheckedContinuation { continuation in
            let ctx = LAContext()
            var err: NSError?
            guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
                continuation.resume(returning: true)
                return
            }
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}
