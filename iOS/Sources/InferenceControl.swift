import Foundation

// Brain serializes synchronous model calls. The main thread can interrupt one
// without having to wait in that same actor's queue.
final class InferenceControl: @unchecked Sendable {
    static let shared = InferenceControl()
    private let lock = NSLock()
    private var background = false
    private var batterySaving = false
    func updateBattery(_ percent:Int?) {
        lock.withLock {batterySaving = (percent ?? 100) <= 20}
    }
    private var interrupted = false
    private var measuring = false
    private var memoryWarning = false
    private var peak: UInt64 = 0
    private var attempts = 0, opens = 0, reflex = 0, polls = 0

    func setBackground(_ value: Bool) {
        lock.withLock {
            background = value
            if value { interrupted = true }
        }
    }
    func interrupt() { lock.withLock { interrupted = true; memoryWarning = true } }

    static func policy(stopped: Bool, heat: Int, lowPower: Bool) -> Int32 {
        if stopped { return -50 }
        if heat >= 2 { return -51 }
        return heat == 1 || lowPower ? 1 : 0
    }
    func poll() -> Int32 {
        let (stopped, saving) = lock.withLock {
            if measuring {
                peak = max(peak, ka_footprint())
                polls += 1
            }
            return (interrupted || background, batterySaving)
        }
        let device = ProcessInfo.processInfo
        return Self.policy(stopped: stopped || Task.isCancelled,
                           heat: device.thermalState.rawValue, lowPower: device.isLowPowerModeEnabled || saving)
    }
    func check(_ result: Int32 = 0) throws {
        if result == -50 { throw CancellationError() }
        if result == -51 { throw BenchError.overheated }
        switch poll() {
        case -50: throw CancellationError()
        case -51: throw BenchError.overheated
        default: break
        }
    }
    func begin() throws {
        lock.withLock { interrupted = background; attempts += 1 }
        try check()
    }
    func attach(_ handle: UnsafeMutableRawPointer) {
        lock.withLock { opens += 1 }
        ka_set_guard(handle, { InferenceControl.shared.poll() })
    }
    func classified() { lock.withLock { reflex += 1 } }

    // Only synthetic on-device checks enable sampling. No input text is collected.
    func startMeasurement() {
        lock.withLock {
            measuring = true
            memoryWarning = false
            peak = ka_footprint()
            attempts = 0; opens = 0; reflex = 0; polls = 0
        }
    }
    func finishMeasurement() -> [String:String] {
        lock.withLock {
            measuring = false
            let end = ka_footprint()
            return ["memoryWarning":String(memoryWarning), "attempts": String(attempts), "opens": String(opens),
                    "reflex": String(reflex), "checks": String(polls),
                    "peakBytes": String(max(peak, end)), "endBytes": String(end)]
        }
    }
}
