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
            // 失败即拒绝（fail-closed）：设备未设置密码或生物识别不可用时绝不放行，
            // 否则 Face ID 锁形同虚设。
            guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
                continuation.resume(returning: false)
                return
            }
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}
