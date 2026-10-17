import CoreMotion

// Reports how far the phone is rolled from upright, in radians, or nil while it's held flat.
// Nothing is reported without motion sensors, as in the simulator.
final class LevelMonitor {
    private let motion = CMMotionManager()

    func start(_ update: @escaping @MainActor (Double?) -> Void) {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { data, _ in
            let tilt = data.flatMap { abs($0.gravity.z) < 0.8 ? atan2($0.gravity.x, -$0.gravity.y) : nil }
            MainActor.assumeIsolated { update(tilt) }
        }
    }

    func stop() { motion.stopDeviceMotionUpdates() }
}
