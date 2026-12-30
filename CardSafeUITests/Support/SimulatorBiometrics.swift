import LocalAuthentication
import notify
import XCTest

/// Drives the simulator's Face ID from a UI test, the same way the Simulator's Features menu does.
enum SimulatorBiometrics {
    /// Returns once the system knows about it. A prompt that comes up before asks for the device passcode,
    /// and a face shown to that one has no effect.
    @MainActor
    static func enroll() {
        setEnrolled(true)
        XCTAssertTrue(poll(for: 15) {
            LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        }, "The simulator did not take the face")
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
