import Foundation

enum KeybindSaveResult: Equatable {
    case saved
    case refused(String)
    case savedButMissing(String)
}

enum KeybindsFile {
    /// Writes `text` atomically to `path` after resolving symlinks, and restores the file's POSIX permissions.
    static func write(_ text: String, to path: String) throws {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        try Data(text.utf8).write(to: url, options: .atomic)
        if let permissions { try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path) }
    }
}
