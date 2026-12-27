import AppKit
import SwiftUI
import Darwin

// Same native view and fixed fake delay on both revisions. No app entry point,
// activation, window order-front, USB transport, subprocesses or external services.
@main @MainActor struct Workload {
    static func uptime() -> Double { ProcessInfo.processInfo.systemUptime }
    static func footprintMiB() -> Double {
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
            }
        }
        precondition(result == KERN_SUCCESS)
        return Double(info.phys_footprint) / 1_048_576
    }
    static func cpuSeconds() -> Double {
        var u = rusage()
        precondition(getrusage(RUSAGE_SELF, &u) == 0)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) +
            Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }
    static func pause(_ ms: Int) async { try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000) }
    static func measureIdle(_ name: String) async {
        let c = cpuSeconds(), t = uptime(), s = Phone.change { $0.scans }
        await pause(5000)
        print(String(format: "%@ 5s CPU %.3f%%, physical %.2f MiB, new scans %d", name,
                     100 * (cpuSeconds()-c)/(uptime()-t), footprintMiB(), Phone.change { $0.scans - s }))
    }

    static func main() async {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Phone.change { $0.delay = 0.045; $0.rows = [Device(udid: "synthetic-A", name: "Fixture phone", isUSB: true)] }
        var latencies = [Double]()
        let initialMemory = footprintMiB()
        for _ in 0..<20 {
            let start = uptime()
            let m = Model()
            #if !BASELINE
            m.appear()
            #endif
            latencies.append(1000 * (uptime() - start))
            await pause(65)
            precondition(m.selected?.id == "synthetic-A")
            #if !BASELINE
            m.disappear()
            #endif
        }
        print(String(format:"20 model opens: median %.3f ms max %.3f ms; initial %.2f MiB after %.2f MiB",
            latencies.sorted()[10],latencies.max()!,initialMemory,footprintMiB()))

        await hostedPass()
        await measureIdle("closed window, host released")
        print("fixture totals: \(Phone.change { $0.scans }) inventory calls, \(Phone.change { $0.sets + $0.clears }) actions")
    }
    static func hostedPass() async {
        // Exercise real AppKit native hosting/layout/raster; window never presented.
        let rect = NSRect(x:0,y:0,width:430,height:412)
        let window = NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:true)
        window.isReleasedWhenClosed = false
        #if BASELINE
        let host = NSHostingView(rootView: ContentView())
        #else
        let m = Model()
        let host = NSHostingView(rootView: ContentView(model:m))
        #endif
        window.contentView = host
        host.frame = rect
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in:rect) else { fatalError("no bitmap") }
        await pause(120)
        host.layoutSubtreeIfNeeded()
        host.cacheDisplay(in:rect,to:bitmap)
        let colours = Set(stride(from:0,to:bitmap.pixelsHigh,by:4).flatMap { y in
            stride(from:0,to:bitmap.pixelsWide,by:4).map { x in
                bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB).map {
                    (Int($0.redComponent*255)<<16) | (Int($0.greenComponent*255)<<8) | Int($0.blueComponent*255)
                } ?? -1
            }
        })
        precondition(!window.isVisible && bitmap.pixelsWide > 0 && colours.count > 1)
        print("hidden native render \(bitmap.pixelsWide)x\(bitmap.pixelsHigh); \(colours.count) sampled colors; window visible = \(window.isVisible)")
        if let file = CommandLine.arguments.dropFirst().first {
            try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:file))
        }
        await measureIdle("hidden attached view")
        window.contentView = nil; window.close()
        #if !BASELINE
        m.disappear()
        #endif
    }
}
