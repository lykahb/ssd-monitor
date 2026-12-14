import Foundation

struct Identity: Hashable {
    let pid: Int32
    let start: UInt64
}

typealias Snapshot = [Identity: UInt64]

func usage(_ pid: Int32) -> (Identity, UInt64)? {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) {
        proc_pid_rusage(pid, RUSAGE_INFO_V4,
            UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
    }
    guard result == 0 else { return nil }
    return (Identity(pid: pid, start: info.ri_proc_start_abstime), info.ri_diskio_byteswritten)
}

func snapshot() -> Snapshot {
    var pids = [Int32](repeating: 0, count: max(1024, Int(proc_listallpids(nil, 0)) * 2))
    let count = proc_listallpids(&pids, Int32(pids.count * 4))
    var values = Snapshot()
    for pid in pids.prefix(max(0, Int(count))) where pid > 0 {
        if let (key, bytes) = usage(pid) { values[key] = bytes }
    }
    return values
}

struct Rule {
    let seconds: Int
    let limit: UInt64
    var perProcess = false
}

struct Alert {
    let rule: Rule
    let total: UInt64
    let writers: [(key: Identity, value: UInt64)]
}

// Update totals incrementally so long windows don't rescan hours of data each poll.
private struct RollingWrites {
    let duration: Double
    init(duration: Double) { self.duration = duration }
    private var samples: [(time: Double, writes: Snapshot)] = []
    private var head = 0
    private(set) var totals = Snapshot()

    mutating func add(_ writes: Snapshot, time: Double) {
        while head < samples.count && time - samples[head].time >= duration {
            for (id, bytes) in samples[head].writes {
                totals[id]! -= bytes
                if totals[id] == 0 { totals[id] = nil }
            }
            head += 1
        }
        if head >= 128 && head * 2 >= samples.count {
            samples.removeFirst(head)
            head = 0
        }
        if !writes.isEmpty {
            samples.append((time, writes))
            for (id, bytes) in writes { totals[id, default: 0] += bytes }
        }
    }
}

private struct Window {
    let rule: Rule
    private var rolling: RollingWrites
    // nil is the combined threshold. Process cooldowns follow PID and start time.
    private var cooldown: [Identity?: Double] = [:]

    init(_ rule: Rule) {
        self.rule = rule
        rolling = RollingWrites(duration: Double(rule.seconds))
    }

    mutating func update(_ writes: Snapshot, time: Double) -> [Alert] {
        rolling.add(writes, time: time)
        let totals = rolling.totals
        let duration = rolling.duration
        cooldown = cooldown.filter { $0.value > time }
        if rule.perProcess {
            var alerts = [Alert]()
            for (id, bytes) in totals where bytes >= rule.limit && cooldown[id] == nil {
                alerts.append(Alert(rule: rule, total: bytes, writers: [(id, bytes)]))
                cooldown[id] = time + duration
            }
            return alerts
        }
        guard cooldown[nil] == nil else { return [] }
        let total = totals.values.reduce(0, +)
        guard total >= rule.limit else { return [] }
        cooldown[nil] = time + duration
        return [Alert(rule: rule, total: total, writers: totals.sorted { $0.value > $1.value })]
    }
}

struct Statistics {
    private var samples: [(time: Double, bytes: UInt64)] = []
    private var head = 0
    private(set) var dailyBytes: UInt64 = 0
    private(set) var start: Double?
    private(set) var last: Double?

    var periodLabel: String? {
        guard let start, let last else { return nil }
        let seconds = max(0, Int(last - start))
        if seconds >= 86400 { return "Last 24 hours" }
        if seconds < 60 { return "Last \(seconds) sec" }
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        if hours == 0 { return "Last \(minutes) min" }
        if minutes == 0 { return "Last \(hours) hr" }
        return "Last \(hours) hr \(minutes) min"
    }

    static let writerDuration: TimeInterval = 300
    private var recent = RollingWrites(duration: writerDuration)
    var writers: Snapshot { recent.totals }

    var writersHeading: String {
        guard let start, let last, last > start else { return "Top writers" }
        let seconds = max(1, Int(min(Self.writerDuration, last - start).rounded()))
        if seconds < 60 { return "Top writers · last \(seconds) sec" }
        let minutes = seconds / 60
        let remainder = seconds % 60
        let suffix = remainder == 0 ? "" : " \(remainder) sec"
        return "Top writers · last \(minutes) min\(suffix)"
    }

    private(set) var rate: UInt64?

    mutating func update(_ writes: Snapshot, time: Double) {
        if start == nil { start = time }
        let bytes = writes.values.reduce(0, +)
        if let last, time > last {
            let elapsed = time - last
            rate = UInt64(Double(bytes) / elapsed)
        } else {
            rate = nil
        }
        last = time
        recent.add(writes, time: time)
        // Retain only one aggregate count per poll for the daily total.
        samples.append((time, bytes))
        dailyBytes += bytes
        while time - samples[head].time >= 86400 {
            dailyBytes -= samples[head].bytes
            head += 1
        }
        if head >= 1024 {
            samples.removeFirst(head)
            head = 0
        }
    }
}

struct Monitor {
    private(set) var stats = Statistics()
    private var windows: [Window]
    private(set) var active: Set<Identity> = []
    private var previous: Snapshot = [:]
    private var lastTick: UInt64?
    init(_ rules: [Rule]) { windows = rules.map(Window.init) }

    mutating func sample(_ current: Snapshot, tick: UInt64, time: Double) -> [Alert] {
        defer { previous = current; lastTick = tick }
        guard let lastTick else {
            stats.update([:], time: time)
            return []
        }
        var writes = Snapshot()
        for (key, bytes) in current {
            // Only count lifetime writes when the process started since the last poll.
            guard let old = previous[key] ?? (key.start >= lastTick ? 0 : nil),
                  bytes > old else { continue }
            writes[key] = bytes - old
        }
        stats.update(writes, time: time)
        active = Set(writes.keys)
        var alerts = [Alert]()
        for index in windows.indices {
            alerts += windows[index].update(writes, time: time)
        }
        return alerts
    }
}
