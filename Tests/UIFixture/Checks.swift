import AppKit
import SwiftUI
import Darwin

@main @MainActor struct Checks {
    static var failures = 0
    static var checks = 0
    static func check(_ ok: Bool, _ label: String) {
        checks += 1; if !ok { failures += 1 }; print("\(ok ? "PASS" : "FAIL") \(label)")
    }
    static func settle() async { try? await Task.sleep(nanoseconds: 120_000_000) }
    static func main() async {
        let a = Device(udid: "synthetic-A", name: "One", isUSB: true)
        let b = Device(udid: "synthetic-B", name: "One", isUSB: true)
        let r = Device(udid: "synthetic-network", name: "Wireless", isUSB: false)
        Phone.change { $0.rows = [a,b,r] }
        let start = ProcessInfo.processInfo.systemUptime
        let m = Model()
        #if !BASELINE
        m.appear()
        #endif
        let submit = 1000 * (ProcessInfo.processInfo.systemUptime - start)
        print(String(format: "launch main-thread submit %.2f ms with a 45 ms fake inventory",submit))
        check(submit < 30, "opening a window does not synchronously wait for inventory")
        await settle()
        check(m.selected == nil, "two USB targets require a deliberate choice")
        #if !BASELINE
        m.select(a.id)
        #endif
        m.apply(.london); m.apply(.oxford); m.reset(); m.refresh()
        await settle()
        check(Phone.change { $0.sets == 1 && $0.clears == 0 && $0.scans == 1 }, "single flight including mixed actions and refresh")
        check(!m.status.contains("now in") && m.status.contains("not verified"), "acknowledgement does not claim observed GPS")
        Phone.change { $0.rows = [b,r] }
        m.refresh(); await settle()
        check(m.selected == nil, "unplugging selected target does not select its replacement")
        check(m.current == nil, "last request is not shown on another target")
        Phone.change { $0.rows = [r] }; m.refresh(); await settle()
        check(m.selected == nil, "wireless is never implicitly eligible")
        Phone.change { $0.scanFail = true }; m.refresh(); await settle()
        check(m.isError && !m.status.contains("No iPhone"), "inventory failure is not reported as an empty inventory")
        #if !BASELINE
        Phone.change { $0.scanFail = false; $0.rows = [a,b] }
        m.refresh(); await settle(); m.select(a.id)
        m.reset(); await settle()
        check(!m.isError && m.status.contains("not verified"), "clear acknowledges a request, not real-GPS state")
        Phone.change { $0.actionFail = true }; m.apply(.london); await settle()
        check(m.isError && m.current == nil, "action failure is visible and does not create confirmation")
        Phone.change { $0.actionFail = false }
        let scan0 = Phone.change { $0.scans }
        m.apply(.london)
        let until = ProcessInfo.processInfo.systemUptime + 2
        while Phone.change({ $0.sets }) < 3 && ProcessInfo.processInfo.systemUptime < until {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        check(Phone.change { $0.sets == 3 }, "slow job actually started before window close")
        var drained = false
        m.disappear(); m.whenDrained { drained = true }
        m.appear(); m.select(b.id); m.apply(.oxford)
        await settle()
        check(drained && Phone.change { $0.cancellations == 1 && $0.scans == scan0 + 1 }, "owner cancellation drains old job before rescan on reopen")
        check(m.selected == nil && m.current == nil && !m.isError, "late result cannot repopulate reopened owner")
        let idleScans = Phone.change { $0.scans }; m.appear(); await settle(); m.disappear(); await settle()
        check(Phone.change { $0.scans == idleScans }, "duplicate appear and closed idle cause no new scans")
        weak var gone: Model?
        var extra: Model? = Model(); gone = extra; extra?.appear(); extra = nil; await settle()
        check(gone == nil, "unowned model is released during slow inventory")
        #endif
        print("\(checks - failures)/\(checks) passed")
        exit(failures == 0 ? 0 : 1)
    }
}
