import Foundation

func executable(_ pid: Int32) -> String {
    var path = [CChar](repeating: 0, count: 4096)
    if proc_pidpath(pid, &path, UInt32(path.count)) > 0 ||
       proc_name(pid, &path, UInt32(path.count)) > 0 {
        return String(cString: path)
    }
    return "unknown"
}

struct Details {
    let path: String
    var isSystem = false
    private(set) var parentPID: Int32?
    private(set) var parentPath: String?
    private(set) var directory: String?

    var context: String {
        var lines = [String]()
        if let parentPID, let parentPath { lines.append("Parent \(parentPID)  \(parentPath)") }
        if let directory { lines.append("Working directory  \(directory)") }
        return lines.joined(separator: "\n    ")
    }
    var name: String { (path as NSString).lastPathComponent }

    init(_ id: Identity) {
        let pid = id.pid
        let binary = executable(pid)
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
            let parent = Int32(info.pbi_ppid)
            parentPID = parent
            parentPath = executable(parent)
        }
        var dirs = proc_vnodepathinfo()
        let length = Int32(MemoryLayout.size(ofValue: dirs))
        if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &dirs, length) == length {
            let cwd = withUnsafeBytes(of: &dirs.pvi_cdir.vip_path) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            if !cwd.isEmpty { directory = cwd }
        }
        if usage(pid)?.0 == id {
            path = binary
        } else {
            path = "unavailable"
            parentPID = nil
            parentPath = nil
            directory = nil
        }
    }
}
