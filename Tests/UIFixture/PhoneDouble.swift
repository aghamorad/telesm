import Foundation

// No production transport is linked: this fixture cannot inspect or operate a device.
struct Device: Identifiable, Hashable {
    let udid: String; let name: String; let isUSB: Bool
    var id: String { udid }
}
struct Spot: Identifiable, Hashable {
    let id: String; var city: String { id }; var detail: String { "Fixture" }
    static let newYork = Spot(id: "A"), london = Spot(id: "B"), oxford = Spot(id: "C")
}
struct RunResult { let ok: Bool; let output: String }
struct DeviceScanError: LocalizedError { var errorDescription: String? { "Fixture inventory unavailable." } }

final class RunCancellation {
    private let lock = NSLock()
    private var flag = false
    func cancel() { lock.lock(); defer { lock.unlock() }; flag = true }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
enum Phone {
    struct State {
        var rows: [Device] = []
        var scanFail = false, actionFail = false
        var scans = 0, sets = 0, clears = 0, cancellations = 0
        var delay = 0.045
    }
    static private let lock = NSLock()
    static private var state = State()
    static func change<T>(_ body: (inout State) -> T) -> T {
        lock.lock(); defer { lock.unlock() }; return body(&state)
    }
    static func scanDevices(cancellation: RunCancellation? = nil) -> Result<[Device], DeviceScanError> {
        let delay = change { $0.scans += 1; return $0.delay }
        Thread.sleep(forTimeInterval: delay)
        return change { $0.scanFail ? .failure(DeviceScanError()) : .success($0.rows) }
    }
    static func devices() -> [Device] { (try? scanDevices().get()) ?? [] }
    static func set(_ spot: Spot, device: Device?, cancellation: RunCancellation? = nil) -> RunResult {
        change { $0.sets += 1 }; return action(cancellation)
    }
    static func clear(device: Device?, cancellation: RunCancellation? = nil) -> RunResult {
        change { $0.clears += 1 }; return action(cancellation)
    }
    private static func action(_ cancellation: RunCancellation?) -> RunResult {
        let delay = change { $0.delay }
        Thread.sleep(forTimeInterval: delay)
        return change {
            if Task.isCancelled && cancellation?.cancelled == true { $0.cancellations += 1 }
            return RunResult(ok: !$0.actionFail, output: "fixture diagnostic")
        }
    }
    static func readable(_ result: RunResult, fallback: String) -> String { result.output }
}
