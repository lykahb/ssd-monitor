import AppKit
import UserNotifications

let history = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/SSD Monitor/alerts.txt")
let defaults = "300=2048,3600=4096,21600=15360"
let processDefaults = "300=1024,3600=2048,21600=8192"
let arguments = Array(CommandLine.arguments.dropFirst())
let foreground = arguments.first == "watch"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func parse(_ spec: String, perProcess: Bool = false) -> [Rule] {
    var seen = Set<Int>()
    return spec.components(separatedBy: ",").map {
        let pair = $0.components(separatedBy: "=")
        guard pair.count == 2, let seconds = Int(pair[0]), (5...86400).contains(seconds),
              seen.insert(seconds).inserted, let mib = UInt64(pair[1]), (1...1000000000).contains(mib)
        else { fail("Use unique windows in seconds and limits in MiB, e.g. \(defaults)") }
        return Rule(seconds: seconds, limit: mib << 20, perProcess: perProcess)
    }
}

func format(_ bytes: UInt64) -> String {
    String(format: "%.1f MiB", Double(bytes) / 1048576)
}

func save(_ report: String) {
    do {
        try FileManager.default.createDirectory(at: history.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let old = (try? String(contentsOf: history, encoding: .utf8)) ?? ""
        let entries = old.components(separatedBy: "\n\n").prefix(99)
        try ([report] + entries).joined(separator: "\n\n").write(to: history, atomically: true, encoding: .utf8)
    } catch { NSLog("Cannot save alert: %@", error.localizedDescription) }
}

final class Watcher: NSObject, UNUserNotificationCenterDelegate {
    var statusMenu: StatusMenu?
    var monitor: Monitor
    var details = [Identity: (time: Double, info: Details)]()
    private let signatures = DispatchQueue(label: "local.ssd-monitor.signatures", qos: .utility)
    let lifetime: Double

    init(_ rules: [Rule]) {
        monitor = Monitor(rules)
        lifetime = max(Statistics.writerDuration, Double(rules.map { $0.seconds }.max()!))
    }

    func poll() {
        let tick = mach_absolute_time()
        let now = Date.timeIntervalSinceReferenceDate
        let values = snapshot()
        guard !values.isEmpty else { NSLog("No readable processes"); return }
        let alerts = monitor.sample(values, tick: tick, time: now)
        details = details.filter { now - $0.value.time < lifetime }
        for id in monitor.active {
            // An exec can replace the binary without changing the PID or start time.
            if let cached = details[id], cached.info.path == executable(id.pid) {
                details[id]?.time = now
                continue
            }
            let info = Details(id)
            details[id] = (now, info)
            guard statusMenu != nil, SystemProcess.isSystemPath(info.path) else { continue }
            signatures.async { [weak self] in
                guard SystemProcess.matches(id, path: info.path) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard self?.details[id]?.info.path == info.path else { return }
                    self?.details[id]?.info.isSystem = true
                }
            }
        }
        for alert in alerts {
            let scope = alert.rule.perProcess ? "Process" : "Combined"
            let title = "\(scope) · \(format(alert.total)) written within \(alert.rule.seconds)s"
            let lines = alert.writers.prefix(10).map { id, bytes in
                let info = details[id]?.info ?? Details(id)
                return "\(format(bytes))  PID \(id.pid)  \(info.path)\n    \(info.context)"
            }
            let report = (["\(ISO8601DateFormatter().string(from: Date()))  \(title)"] + lines)
                .joined(separator: "\n")
            if foreground { print(report); fflush(stdout); continue }
            save(report)
            let body = alert.writers.prefix(3).map { id, bytes in
                "\(details[id]?.info.name ?? "unknown") (\(id.pid))  \(format(bytes))"
            }.joined(separator: "\n")
            notify(title, body)
        }
    }

    func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: nil)) { error in
            if let error { NSLog("Notification failed: %@", error.localizedDescription) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async {
            if FileManager.default.fileExists(atPath: history.path) { NSWorkspace.shared.open(history) }
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}

if arguments.first == "history" {
    print((try? String(contentsOf: history, encoding: .utf8)) ?? "No saved alerts.")
    exit(0)
}
let env = ProcessInfo.processInfo.environment
func configuredRules() -> [Rule] {
    let spec = arguments.dropFirst().first ?? env["SSD_RULES"] ?? defaults
    return parse(spec) + parse(env["SSD_PROCESS_RULES"] ?? processDefaults, perProcess: true)
}
if arguments.first == "check" {
    let rules = configuredRules()
    print("Valid thresholds (\(rules.count) windows)")
    exit(0)
}
if arguments.first == "top" {
    let tick = mach_absolute_time()
    let first = snapshot()
    print("Sampling \(first.count) readable processes for 5 seconds…")
    Thread.sleep(forTimeInterval: 5)
    var monitor = Monitor([Rule(seconds: 5, limit: 1)])
    _ = monitor.sample(first, tick: tick, time: 0)
    for alert in monitor.sample(snapshot(), tick: mach_absolute_time(), time: 5) {
        for (id, bytes) in alert.writers.prefix(10) {
            let info = Details(id)
            print("\(bytes) bytes  PID \(id.pid)  \(info.path)\n    \(info.context)")
        }
    }
    exit(0)
}
guard arguments.isEmpty || foreground else { fail("Use top, history or watch [seconds=MiB,...]") }
let watcher = Watcher(configuredRules())
if !foreground {
    guard Bundle.main.bundleIdentifier != nil else { fail("Launch the app bundle or use watch") }
    _ = NSApplication.shared
    watcher.statusMenu = StatusMenu(watcher)
    let center = UNUserNotificationCenter.current()
    center.delegate = watcher
    center.requestAuthorization(options: [.alert]) { allowed, error in
        if !allowed { NSLog("Notifications unavailable: %@", error?.localizedDescription ?? "permission denied") }
    }
}
watcher.poll()
let timer = Timer(timeInterval: 5, repeats: true) { _ in watcher.poll() }
RunLoop.main.add(timer, forMode: .common)
if foreground { RunLoop.main.run() } else { NSApplication.shared.run() }
