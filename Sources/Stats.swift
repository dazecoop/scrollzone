// Counts how much time events spend in ScrollZone's event tap, from real use.
// `kill -USR1 <pid>` writes a summary to ~/Library/Logs/ScrollZone-stats.txt.

import Foundation
import CoreGraphics

final class TapStats {
    struct Series {
        var count = 0
        var sum: UInt64 = 0
        var max: UInt64 = 0
        /// Upper bounds in µs; the last bucket is everything above.
        static let bounds: [UInt64] = [50, 100, 250, 500, 1000, 2000, 5000, 10000]
        var buckets = [Int](repeating: 0, count: bounds.count + 1)

        mutating func add(_ ns: UInt64) {
            count += 1; sum += ns; max = Swift.max(max, ns)
            let us = ns / 1000
            buckets[Series.bounds.firstIndex { us < $0 } ?? Series.bounds.count] += 1
        }

        func line(_ name: String) -> String {
            guard count > 0 else { return "\(name): no events\n" }
            var s = String(format: "%@: %d events, mean %.1f µs, max %.1f µs\n", name, count,
                           Double(sum) / Double(count) / 1000, Double(max) / 1000)
            for (i, n) in buckets.enumerated() where n > 0 {
                let lo = i == 0 ? 0 : Series.bounds[i - 1]
                let hi = i < Series.bounds.count ? "\(Series.bounds[i]) µs" : "∞"
                s += String(format: "    %6llu µs – %@: %d (%.1f%%)\n", lo, hi, n, 100 * Double(n) / Double(count))
            }
            return s
        }
    }

    /// From the event's creation (its timestamp) to the moment the tap callback starts.
    var scrollDelay = Series()
    /// Time spent inside the callback for a scroll.
    var scrollWork = Series()
    var clickDelay = Series()
    /// With --measure-latency: from ScrollZone's tap receiving a scroll to a second,
    /// listen-only tap after it receiving the same event. That's ScrollZone's own work
    /// plus handing the event back, plus one extra hop to the probe.
    var scrollAdded = Series()
    /// When the process started (not when this object was first used).
    let started: Date = {
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &kp, &size, nil, 0)
        let tv = kp.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6)
    }()

    static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    static let tickToNs: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    /// How long ago an event was created, in ns. CGEvent timestamps aren't documented
    /// precisely (mach ticks or ns, with or without sleep time), so on the first event
    /// the clock that puts it within a second of now is picked and kept.
    private static let clocks: [(String, () -> UInt64, Bool)] = [
        ("mach ticks", { mach_absolute_time() }, true),
        ("mach continuous ticks", { mach_continuous_time() }, true),
        ("uptime ns", { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }, false),
        ("monotonic ns", { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }, false),
    ]
    private(set) static var clock: Int?
    static var clockName: String { clock.map { clocks[$0].0 } ?? "not yet known" }

    static func age(ofEventAt ts: UInt64) -> UInt64? {
        guard ts > 0 else { return nil }
        func age(_ i: Int) -> UInt64? {
            let (_, now, ticks) = clocks[i]
            let n = now()
            guard n >= ts else { return nil }
            return ticks ? UInt64(Double(n - ts) * tickToNs) : n - ts
        }
        if let c = clock { return age(c) }
        for i in clocks.indices { if let a = age(i), a < 1_000_000_000 { clock = i; return a } }
        return nil
    }

    private var source: DispatchSourceSignal?

    func installSignalHandler(extra: @escaping () -> String) {
        signal(SIGUSR1, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            var r = Self.usage()
            r += String(format: "uptime %.0f s\n", Date().timeIntervalSince(self.started))
            r += extra()
            r += "event clock: \(Self.clockName)\n"
            r += self.scrollDelay.line("scroll: event → tap")
            r += self.scrollWork.line("scroll: time in tap")
            r += self.clickDelay.line("click: event → tap")
            r += self.scrollAdded.line("scroll: ScrollZone tap → next tap (--measure-latency)")
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ScrollZone-stats.txt")
            try? r.write(to: url, atomically: true, encoding: .utf8)
        }
        src.resume()
        source = src
    }

    static func usage() -> String {
        var ru = rusage()
        getrusage(RUSAGE_SELF, &ru)
        let cpu = Double(ru.ru_utime.tv_sec + ru.ru_stime.tv_sec) + Double(ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1e6
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        return String(format: "cpu %.2f s total, footprint %.1f MB, context switches %d\n", cpu, Double(info.phys_footprint) / 1e6, ru.ru_nivcsw + ru.ru_nvcsw)
    }
}

let tapStats = TapStats()

/// A listen-only tap placed after ScrollZone's, to measure the delay ScrollZone adds.
final class LatencyProbe {
    static let shared = LatencyProbe()
    private var tap: CFMachPort?
    /// Event timestamp → when ScrollZone's tap saw it. Main thread only.
    private var seen: [UInt64: UInt64] = [:]
    var active: Bool { tap != nil }

    func noteHead(_ event: CGEvent, at t: UInt64) {
        guard active, event.timestamp != 0 else { return }
        if seen.count > 256 { seen.removeAll(keepingCapacity: true) }
        seen[event.timestamp] = t
    }

    func start() {
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                eventsOfInterest: mask, callback: { _, type, event, _ in
            let now = TapStats.now()
            if type == .scrollWheel, let t0 = LatencyProbe.shared.seen.removeValue(forKey: event.timestamp) {
                tapStats.scrollAdded.add(now - t0)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil)
        guard let tap else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}
