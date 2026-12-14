import Foundation
import Security

enum SystemProcess {
    // "anchor apple generic" would also admit third-party developer certificates.
    private static let requirement: SecRequirement? = {
        var result: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple" as CFString, [], &result) == errSecSuccess
        else { return nil }
        return result
    }()

    static func isSystemPath(_ path: String) -> Bool {
        let roots = ["/System/Library/", "/System/Applications/", "/System/Cryptexes/",
                     "/usr/bin/", "/usr/sbin/", "/usr/lib/", "/usr/libexec/",
                     "/bin/", "/sbin/", "/Applications/Safari.app/"]
        return roots.contains { path.hasPrefix($0) }
    }

    static func matches(_ id: Identity, path: String) -> Bool {
        guard isSystemPath(path), let requirement, usage(id.pid)?.0 == id else { return false }
        var code: SecCode?
        let attributes = [kSecGuestAttributePid as String: id.pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
              let code, SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        else { return false }
        return executable(id.pid) == path && usage(id.pid)?.0 == id
    }
}
