import AppKit

final class StatusMenu: NSObject, NSMenuDelegate {
    private unowned let watcher: Watcher
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    private let pasteboard: NSPasteboard

    init(_ watcher: Watcher, pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.watcher = watcher
        super.init()
        let image = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "SSD Monitor")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "SSD Monitor"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
    }

    private func size(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .binary)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func label(_ text: String) {
            menu.addItem(withTitle: text, action: nil, keyEquivalent: "").isEnabled = false
        }
        func heading(_ text: String) {
            let row = menu.addItem(withTitle: text, action: nil, keyEquivalent: "")
            row.attributedTitle = NSAttributedString(string: text, attributes: [
                .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
            ])
        }

        let stats = watcher.monitor.stats
        heading("SSD Monitor")
        if let period = stats.periodLabel {
            label("Write rate    " + (stats.rate.map { size($0) + "/s" } ?? "Sampling…"))
            label("\(period)    \(size(stats.dailyBytes))")
            menu.addItem(.separator())
            heading(stats.writersHeading)
            if stats.writers.isEmpty { label(stats.rate == nil ? "Sampling…" : "No writes detected") }
            for (id, bytes) in stats.writers.sorted(by: { $0.value > $1.value }).prefix(5) {
                let info = watcher.details[id]?.info
                let name = info?.name ?? "Unknown"
                let row = menu.addItem(withTitle: "\(name) (\(id.pid))    \(size(bytes))",
                                       action: nil, keyEquivalent: "")
                if info?.isSystem == true {
                    row.title += "  "
                    row.setAccessibilityLabel(row.title + ", macOS component")
                    row.toolTip = "Apple-signed executable in a macOS system location"
                }
                row.submenu = processMenu(id, info)
            }
        } else {
            label("Waiting for a readable sample…")
        }
        menu.addItem(.separator())
        let saved = FileManager.default.fileExists(atPath: history.path)
        let open = menu.addItem(withTitle: saved ? "Open Alert History…" : "No saved alerts",
                                action: #selector(openHistory), keyEquivalent: "")
        open.target = self
        open.isEnabled = saved
    }

    private func processMenu(_ id: Identity, _ info: Details?) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: "Click to copy"))
        var fields = [("PID", String(id.pid))]
        if let info {
            if info.path != "unavailable" && info.path != "unknown" {
                fields.append(("Process", info.name))
                if info.path != info.name { fields.append(("Executable", info.path)) }
            }
            if info.isSystem { fields.append(("Origin", "macOS component (Apple-signed)")) }
            if let directory = info.directory { fields.append(("Working directory", directory)) }
            if let pid = info.parentPID { fields.append(("Parent PID", String(pid))) }
            if let path = info.parentPath, path != "unknown" { fields.append(("Parent", path)) }
        }
        func addCopyItem(_ title: String, value: String) {
            let row = menu.addItem(withTitle: title, action: #selector(copyDetail(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = value
        }
        for (label, value) in fields {
            addCopyItem("\(label)    \(value)", value: value)
        }
        if fields.count > 1 {
            menu.addItem(.separator())
            addCopyItem("Copy All Details", value: fields.map { "\($0.0): \($0.1)" }.joined(separator: "\n"))
            menu.items.last?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        }
        return menu
    }

    @objc private func copyDetail(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    @objc private func openHistory() {
        NSWorkspace.shared.open(history)
    }
}
