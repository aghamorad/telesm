// Build alongside Phone.swift using swiftc; the only child is this synthetic fixture binary.
// No production executable discovery, device enumeration, network, or simulation actions.
import Foundation
import Darwin

@main struct ProcessFixtures {
    static let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
    static func run(_ kind: String, _ extra: [String] = [], timeout: Double = 3,
                    token: RunCancellation? = nil) -> RunResult {
        ToolProcess.run(executable: executable, arguments: ["--fixture", kind] + extra,
                        environment: ProcessInfo.processInfo.environment, timeout: timeout, cancellation: token)
    }
    static func emit(_ string: String, _ file: FileHandle) { file.write(Data(string.utf8)) }
    static func fixture(_ a: [String]) {
        let out = FileHandle.standardOutput, err = FileHandle.standardError
        switch a[0] {
        case "quick": print("sentinel")
        case "io": print("[]"); emit("diagnostic", err)
        case "bad": print("[]"); emit("synthetic failure", err); exit(2)
        case "large":
            let block = Data(repeating: 65, count: 16_384)
            for _ in 0..<1024 { out.write(block) }
        case "both":
            let block = Data(repeating: 66, count: 8_192)
            for _ in 0..<24 { out.write(block); err.write(block) }; emit("TAIL", out)
        case "failLarge":
            let block = Data(repeating: 67, count: 16_384)
            for _ in 0..<128 { err.write(block) }; emit("ERROR-TAIL", err); exit(3)
        case "badUTF8": out.write(Data([0xff]))
        case "earlyEOF": try! out.close(); try! err.close(); usleep(110_000)
        case "linger":
            // A second instance holds stdout briefly; the parent's runner must not wait for it indefinitely.
            let p = Process(); p.executableURL = URL(fileURLWithPath: executable)
            p.arguments = ["--fixture","holdFD"]; try! p.run()
        case "holdFD": usleep(1_200_000)
        case "ignoreTerm":
            signal(SIGTERM, SIG_IGN)
            try! String(getpid()).write(toFile: a[1], atomically: true, encoding: .utf8)
            sleep(3)
        default: exit(90)
        }
    }
    static func main() {
        let a = Array(CommandLine.arguments.dropFirst())
        if a.first == "--fixture" { fixture(Array(a.dropFirst())); return }
        if a.first == "bench" { for _ in 0..<10 { precondition(run("quick").ok) }; return }
        if a.first == "large" { let r=run("large"); print("large output: \(r.ok) chars=\(r.output.utf8.count)"); return }
        var failed = 0, total = 0
        func check(_ label: String, _ good: Bool) {
            total += 1; print("\(good ? "PASS" : "FAIL"): \(label)"); if !good { failed += 1 }
        }
        let io = run("io"); check("stdout not contaminated by stderr", io.ok && io.output == "[]")
        let busy = run("both")
        check("both streams fully drained, final stdout preserved", busy.ok && busy.output.utf8.count == 24*8192+4 && busy.output.hasSuffix("TAIL"))
        let bad = run("bad"); check("failure preserves diagnostic not JSON", !bad.ok && bad.output == "synthetic failure")
        let large = run("large"); check("reject over-limit stdout with bounded error", !large.ok && large.output.contains("limit") && large.output.count < 150)
        let huge = run("failLarge"); check("bounded diagnostic retains final line", !huge.ok && huge.output.hasSuffix("ERROR-TAIL") && huge.output.utf8.count <= 16_384)
        let invalid = run("badUTF8"); check("invalid UTF-8 rejected", !invalid.ok)
        let eof = run("earlyEOF"); check("early EOF still waits for child exit", eof.ok)
        let now = ProcessInfo.processInfo.systemUptime
        let stuck = run("linger")
        check("inherited pipe gives explicit bounded failure", !stuck.ok && stuck.output.contains("pipe") && ProcessInfo.processInfo.systemUptime - now < 1.15)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Telesm-process-fixtures-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: tmp) }
        func reaped(_ path: String) -> Bool {
            guard let s = try? String(contentsOfFile: path, encoding: .utf8), let pid = Int32(s) else { return false }
            return kill(pid, 0) == -1 && errno == ESRCH
        }
        let path = tmp.appendingPathComponent("child").path
        let start = ProcessInfo.processInfo.systemUptime
        let timed = run("ignoreTerm",[path],timeout:0.35)
        check("timeout returns and reaps TERM-ignoring child", !timed.ok && timed.output.contains("timed out") && reaped(path) && ProcessInfo.processInfo.systemUptime - start < 1.5)
        let ct = RunCancellation(); ct.cancel()
        check("pre-cancelled call never launches", run("quick",token:ct).output == "Cancelled.")
        let cp = tmp.appendingPathComponent("cancelled-child").path
        let ct2 = RunCancellation()
        DispatchQueue.global().asyncAfter(deadline: .now()+0.35) { ct2.cancel() }
        let cancelled = run("ignoreTerm",[cp],token:ct2)
        check("mid-flight cancellation wakes and reaps the owned child", !cancelled.ok && cancelled.output == "Cancelled." && reaped(cp))
        func parse(_ s: String, _ ok: Bool = true) -> [Device]? { try? Phone.parseDevices(RunResult(ok:ok,output:s)).get() }
        check("true empty distinguished from failure", parse("[]") == [] && parse("[]",false) == nil)
        check("malformed list rejected, no bracket scraping", parse("noise []") == nil && parse("{}") == nil)
        check("invalid and conflicting identities rejected", parse("[{}]") == nil && parse(#"[{"Identifier":"bad id"}]"#) == nil && parse(#"[{"Identifier":"A","UniqueDeviceID":"B"}]"#) == nil)
        let rows = parse(#"[{"Identifier":"TEST-A","ConnectionType":"Network"},{"Identifier":"TEST-A","ConnectionType":"uSb","DeviceName":"Fixture"},{"UniqueDeviceID":"TEST-B","ConnectionType":"notusb"}]"#)
        check("stable unique IDs, exact USB type, alias fallback", rows?.count == 2 && rows?[0].isUSB == true && rows?[0].name == "Fixture" && rows?[1].isUSB == false)
        let missing = ToolProcess.run(executable:tmp.appendingPathComponent("no-such-fixture").path,arguments:[],environment:[:],timeout:1)
        check("launch failure does not masquerade as empty result", !missing.ok && missing.output.contains("start"))
        let message = RunResult(ok: false, output:String(repeating: "noise\n",count:20_000)+"  final line  \n  ")
        check("last useful diagnostic without per-line arrays", Phone.readable(message, fallback:"missing") == "final line")
        // Count only this fixture parent's fds (a private, bounded per-process snapshot).
        func openFDs() -> Int { (0..<256).filter { fcntl(Int32($0), F_GETFD) != -1 }.count }
        let before = openFDs(); var all = true
        for _ in 0..<30 { let r=run("quick"); all = all && r.ok && r.output == "sentinel" }
        check("30 rapid exits preserve tail and fd baseline", all && openFDs() == before)
        print("\(total - failed)/\(total) synthetic process and parsing checks passed.")
        if failed != 0 { try? FileManager.default.removeItem(at: tmp); exit(1) }
    }
}
