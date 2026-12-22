import Foundation
import notify

/// Drives the simulator's Face ID from a UI test, the same way the Simulator's Features menu does.
enum SimulatorBiometrics {
    static func enroll() {
        setEnrolled(true)
    }

    static func unenroll() {
        setEnrolled(false)
    }

    private static func setEnrolled(_ enrolled: Bool) {
        var token: Int32 = 0
        notify_register_check("com.apple.BiometricKit.enrollmentChanged", &token)
        notify_set_state(token, enrolled ? 1 : 0)
        notify_post("com.apple.BiometricKit.enrollmentChanged")
    }

    static func matchFace() {
        notify_post("com.apple.BiometricKit_Sim.pearl.match")
    }

    static func rejectFace() {
        notify_post("com.apple.BiometricKit_Sim.pearl.nomatch")
    }
}
