// Times one launch of a Mac app from the outside: when its first document
// window appears, when that window stops changing, and how much memory the app
// and every helper process it owns are holding after a rest.
//
//   edbench run --app X.app [--file note.md] --label NAME --out DIR
//               [--rest 20] [--limit 90] [--env K=V]... [-- launch arguments]
//   edbench place --app X.app --rect x,y,w,h      size the open window
//
// Build: swiftc -O -o edbench edbench.swift
// Needs Screen Recording (frames) and Accessibility (place) for the terminal.
import AppKit
import CoreMedia
import Darwin
import ScreenCaptureKit

typealias RespFn = @convention(c) (pid_t) -> pid_t
let responsible: RespFn? = {
    guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
    return unsafeBitCast(p, to: RespFn.self)
}()

var timebase: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()
func now() -> Double { sec(mach_absolute_time()) }
func sec(_ t: UInt64) -> Double { Double(t) * Double(timebase.numer) / Double(timebase.denom) / 1e9 }

func allPids() -> [pid_t] {
    var pids = [pid_t](repeating: 0, count: 8192)
    let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    return Array(pids.prefix(Int(max(0, n)))).filter { $0 > 0 }
}
func path(_ pid: pid_t) -> String {
    var b = [CChar](repeating: 0, count: 4096)
    return proc_pidpath(pid, &b, 4096) > 0 ? String(cString: b) : ""
}
func parent(_ pid: pid_t) -> pid_t {
    var i = proc_bsdinfo()
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? pid_t(i.pbi_ppid) : 0
}
/// The app, its children, and the helpers launchd started on its behalf
/// (WebKit's WebContent, GPU and Networking), which macOS marks with the app
/// as their responsible process.
func family(_ root: pid_t) -> [pid_t] {
    let pids = allPids()
    var set: Set<pid_t> = [root]
    for p in pids where p != root && responsible?(p) == root { set.insert(p) }
    var grew = true
    let parents = Dictionary(uniqueKeysWithValues: Set(pids).map { ($0, parent($0)) })
    while grew {
        grew = false
        for (p, q) in parents where !set.contains(p) && set.contains(q) { set.insert(p); grew = true }
    }
    return set.sorted()
}
func usage(_ pid: pid_t) -> (cpu: Double, footprint: UInt64)? {
    var r = rusage_info_current()
    let ok = withUnsafeMutablePointer(to: &r) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0) }
    }
    return ok == 0 ? (sec(r.ri_user_time + r.ri_system_time), r.ri_phys_footprint) : nil
}
func hostTicks() -> (busy: Double, total: Double) {
    var info = host_cpu_load_info(); var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / 4)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &n) } }
    let t = info.cpu_ticks
    let busy = Double(t.0) + Double(t.1) + Double(t.3)
    return (busy, busy + Double(t.2))
}
/// Busy share of the whole machine over `s` seconds, 0 to 1.
func hostBusy(_ s: Double) -> Double {
    let a = hostTicks(); Thread.sleep(forTimeInterval: s); let b = hostTicks()
    return (b.busy - a.busy) / max(1, b.total - a.total)
}

final class Recorder: NSObject, SCStreamOutput {
    struct Shot { let t: Double; let w: Int; let h: Int; let px: [UInt8] }
    var shots: [Shot] = []
    let lock = NSLock()
    var stream: SCStream?
    let scale: Double
    init(scale: Double) { self.scale = scale }
    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let d = content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays[0]
        // A system alert or banner that happens to be open is not part of the editor.
        let alerts = content.applications.filter { ["com.apple.UserNotificationCenter", "com.apple.notificationcenterui"].contains($0.bundleIdentifier) }
        let c = SCStreamConfiguration()
        c.width = Int(Double(d.width) * scale); c.height = Int(Double(d.height) * scale)
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        c.pixelFormat = kCVPixelFormatType_32BGRA; c.showsCursor = false; c.queueDepth = 8
        let s = SCStream(filter: SCContentFilter(display: d, excludingApplications: alerts, exceptingWindows: []), configuration: c, delegate: nil)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames", qos: .userInteractive))
        try await s.startCapture(); stream = s
    }
    func stop() async { try? await stream?.stopCapture() }
    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let info = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
            let raw = info[.status] as? Int, raw == SCFrameStatus.complete.rawValue,
            let pb = sb.imageBuffer else { return }
        let t = (info[.displayTime] as? UInt64).map(sec) ?? now()
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        var g = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { let r = base + y * row; for x in 0..<w { let p = r + x * 4; g[y * w + x] = UInt8((Int(p[0]) + 2 * Int(p[1]) + Int(p[2])) >> 2) } }
        lock.lock(); shots.append(Shot(t: t, w: w, h: h, px: g)); lock.unlock()
    }
}
/// Share of pixels inside `r` that differ by more than 24 levels of 255.
func change(_ a: Recorder.Shot, _ b: Recorder.Shot, _ r: CGRect) -> Double {
    var n = 0, total = 0
    let x0 = max(0, Int(r.minX)), x1 = min(a.w, Int(r.maxX)), y0 = max(0, Int(r.minY)), y1 = min(a.h, Int(r.maxY))
    for y in y0..<y1 { for x in x0..<x1 { total += 1; if abs(Int(a.px[y * a.w + x]) - Int(b.px[y * a.w + x])) > 24 { n += 1 } } }
    return Double(n) / Double(max(1, total))
}
func save(_ s: Recorder.Shot, _ r: CGRect, _ url: URL) {
    let cs = CGColorSpaceCreateDeviceGray()
    var px = s.px
    guard let ctx = CGContext(data: &px, width: s.w, height: s.h, bitsPerComponent: 8, bytesPerRow: s.w, space: cs, bitmapInfo: 0),
        let img = ctx.makeImage()?.cropping(to: r) else { return }
    try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
}
func windows(_ pids: Set<pid_t>) -> [(id: Int, r: CGRect)] {
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return l.compactMap { w in
        guard let p = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(p), (w[kCGWindowLayer as String] as? Int) == 0,
            (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1, let b = w[kCGWindowBounds as String] as? NSDictionary,
            let r = CGRect(dictionaryRepresentation: b), r.width >= 500, r.height >= 350 else { return nil }
        return (w[kCGWindowNumber as String] as? Int ?? 0, r)
    }
}
func running(_ app: URL) -> pid_t? {
    let exe = Bundle(url: app)!.executableURL!.resolvingSymlinksInPath().path
    return allPids().first { path($0) == exe && responsible?($0) != nil && parent($0) == 1 }
}

var args = Array(CommandLine.arguments.dropFirst())
var pass: [String] = []
if let i = args.firstIndex(of: "--") { pass = Array(args[(i + 1)...]); args = Array(args[..<i]) }
func opt(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(2) }
setvbuf(stdout, nil, _IOLBF, 0)
guard let verb = args.first, let appPath = opt("--app") else { fail("usage: edbench run|place --app X.app ...") }
let app = URL(fileURLWithPath: appPath)
_ = NSApplication.shared

if verb == "place" {
    guard let pid = running(app), let v = opt("--rect")?.split(separator: ",").compactMap({ Double($0) }), v.count == 4 else { fail("not running") }
    let ax = AXUIElementCreateApplication(pid); var ws: CFTypeRef?
    AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &ws)
    var p = CGPoint(x: v[0], y: v[1]), s = CGSize(width: v[2], height: v[3])
    for w in ws as? [AXUIElement] ?? [] {
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
    }
    print(windows([pid]).map { "\($0.r)" }); exit(0)
}

guard verb == "run", let label = opt("--label"), let out = opt("--out") else { fail("run needs --label and --out") }
let rest = Double(opt("--rest") ?? "20")!, limit = Double(opt("--limit") ?? "90")!
let outDir = URL(fileURLWithPath: out)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
guard running(app) == nil else { fail("\(label): already running") }

// Start only on a quiet machine: under --idle (12%) busy across all cores for 3 s.
var idle = 1.0, tries = 0
repeat { idle = hostBusy(3); tries += 1 } while idle > Double(opt("--idle") ?? "0.12")! && tries < 40

let scale = 0.5
let rec = Recorder(scale: scale)
let sem = DispatchSemaphore(value: 0)
Task { do { try await rec.start() } catch { fail("capture: \(error)") }; sem.signal() }
sem.wait(); Thread.sleep(forTimeInterval: 0.5)

var cmd = ["-a", app.path]
for (i, a) in args.enumerated() where a == "--env" { cmd += ["--env", args[i + 1]] }
if let f = opt("--file") { cmd.append(f) }
if !pass.isEmpty { cmd += ["--args"] + pass }
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = cmd
let h0 = hostTicks()
let t0 = now()
try! p.run()

var pid: pid_t = 0, tProc = 0.0, tWin = 0.0, rect = CGRect.zero
var samples: [(t: Double, cpu: Double)] = []
var known: [pid_t] = [], lastFam = 0.0
func treeCPU() -> Double {
    if now() - lastFam > 0.5 { known = family(pid); lastFam = now() }
    return known.compactMap { usage($0)?.cpu }.reduce(0, +)
}
while now() - t0 < limit {
    if pid == 0, let q = running(app) { pid = q; tProc = now() - t0 }
    if pid != 0, tWin == 0, let w = windows([pid]).max(by: { $0.r.width * $0.r.height < $1.r.width * $1.r.height }) { tWin = now() - t0; rect = w.r }
    if pid != 0, samples.isEmpty || now() - t0 - samples.last!.t >= 0.1 { samples.append((now() - t0, treeCPU())) }
    if tWin > 0 {
        // Still for 5 s: no frame changed more than 0.5% of the window, and
        // the app used under 10% of one core.
        let t = now()
        if t - t0 > tWin + 5, let a = samples.last(where: { $0.t < t - t0 - 5 }), (samples.last!.cpu - a.cpu) / (samples.last!.t - a.t) < 0.10 {
            rec.lock.lock(); let tail = rec.shots; rec.lock.unlock()
            if let w = windows([pid]).max(by: { $0.r.width * $0.r.height < $1.r.width * $1.r.height }) { rect = w.r }
            let r = rect.applying(.init(scaleX: scale, y: scale))
            if let final = tail.last, !tail.contains(where: { $0.t > t - 5 && change($0, final, r) > 0.005 }) { break }
        }
    }
    Thread.sleep(forTimeInterval: tWin == 0 ? 0.004 : 0.05)
}
let settled = now() - t0 < limit
let h1 = hostTicks()
guard pid != 0, tWin > 0 else { fail("\(label): no window within \(limit) s") }
Task { await rec.stop(); sem.signal() }; sem.wait()

let r = rect.applying(.init(scaleX: scale, y: scale))
let shots = rec.shots.filter { $0.t >= t0 }
let final = shots.last!
// The first frame from which every later frame matches the final one.
var k = shots.count - 1
while k > 0, change(shots[k - 1], final, r) <= 0.005 { k -= 1 }
let tReady = shots[k].t - t0
// The last half second in which the app used more than a quarter of one core.
var tQuiet = 0.0, j = 0
for i in samples.indices { while samples[i].t - samples[j].t > 0.5 { j += 1 }
    if i > j, (samples[i].cpu - samples[j].cpu) / (samples[i].t - samples[j].t) > 0.25 { tQuiet = samples[i].t } }
let cpuLaunch = samples.last!.cpu
let hostSec = (h1.busy - h0.busy) / 100
save(final, r, outDir.appendingPathComponent("\(label)-final.png"))
if k > 0 { save(shots[k - 1], r, outDir.appendingPathComponent("\(label)-before.png")) }

Thread.sleep(forTimeInterval: rest)
var procs: [[String: Any]] = [], total: UInt64 = 0
for q in family(pid) { if let u = usage(q) { total += u.footprint; procs.append(["name": (path(q) as NSString).lastPathComponent, "mb": (Double(u.footprint) / 1e5).rounded() / 10]) } }
let ver = Bundle(url: app)!.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
func ms(_ v: Double) -> Int { Int((v * 1000).rounded()) }
let row: [String: Any] = [
    "label": label, "app": app.deletingPathExtension().lastPathComponent, "version": ver, "file": (opt("--file") ?? "" as String),
    "process_ms": ms(tProc), "window_ms": ms(tWin), "ready_ms": ms(tReady), "quiet_ms": ms(tQuiet), "settled": settled,
    "app_cpu_s": (cpuLaunch * 100).rounded() / 100, "other_cpu_s": ((hostSec - cpuLaunch) * 100).rounded() / 100, "span_ms": ms(samples.last!.t),
    "host_busy_before": (idle * 1000).rounded() / 1000, "frames": shots.count, "memory_mb": (Double(total) / 1e5).rounded() / 10, "processes": procs,
    "window": [rect.minX, rect.minY, rect.width, rect.height], "at": ISO8601DateFormatter().string(from: Date()),
]
print(String(data: try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes]), encoding: .utf8)!)

let ra = NSRunningApplication(processIdentifier: pid)
let fam = family(pid)
ra?.terminate()
for _ in 0..<100 where kill(pid, 0) == 0 { Thread.sleep(forTimeInterval: 0.1) }
if kill(pid, 0) == 0 { FileHandle.standardError.write("\(label): did not quit, killed\n".data(using: .utf8)!); kill(pid, SIGKILL) }
for _ in 0..<50 where fam.contains(where: { kill($0, 0) == 0 }) { Thread.sleep(forTimeInterval: 0.1) }
for q in fam where kill(q, 0) == 0 && parent(q) == 1 && path(q).hasPrefix(app.path) { kill(q, SIGTERM) }
