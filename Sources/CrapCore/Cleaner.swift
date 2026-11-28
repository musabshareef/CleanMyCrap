import AppKit

public enum Cleaner {
    public struct Result: Sendable { public var freed: Int64; public var error: String? }

    public static func remove(_ removal: Removal, size: Int64) async -> Result {
        await Task.detached(priority: .userInitiated) {
            switch removal {
            case .delete, .trash, .trashAll:
                let urls = removal.urls
                guard urls.allSatisfy(isSafeTarget) else { return Result(freed: 0, error: "Refused: outside your home folder") }
                var failure: String?
                for url in urls {
                    do {
                        if removal.isTrash {
                            try await trash(url)
                        } else {
                            try FileManager.default.removeItem(at: url)
                        }
                    } catch {
                        failure = "Some files were locked or protected, so part of it stayed. (\(Cleaner.reason(error)))"
                    }
                }
                let left = urls.reduce(Int64(0)) { $0 + (FS.exists($1) ? FS.size(of: $1) : 0) }
                return Result(freed: max(size - left, 0), error: failure)

            case .commands(let commands):
                for c in commands {
                    let r = await Shell.run(c.executable, c.arguments)
                    if r.status != 0 && !c.allowFailure {
                        let line = r.output.split(separator: "\n").last.map(String.init) ?? "exit \(r.status)"
                        return Result(freed: 0, error: line)
                    }
                }
                return Result(freed: size, error: nil)
            }
        }.value
    }

    /// FileManager first. Files macOS has marked as belonging to another app (com.apple.macl, e.g. screen
    /// recordings on an iCloud Desktop) refuse that with "no permission" (Cocoa 513), even with Full Disk
    /// Access. Finder is allowed to move them, so we ask it, which also keeps Put Back working. The first
    /// time, macOS asks whether Clean My Crap may control Finder.
    static func trash(_ url: URL) async throws {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            let e = error as NSError
            guard e.domain == NSCocoaErrorDomain, e.code == NSFileWriteNoPermissionError else { throw error }
            try await finderTrash(url)
        }
    }

    @MainActor private static func finderTrash(_ url: URL) throws {
        let path = url.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "tell application id \"com.apple.finder\" to delete (POSIX file \"\(path)\" as alias)"
        var info: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return }
        script.executeAndReturnError(&info)
        if info != nil, FileManager.default.fileExists(atPath: url.path) {
            let code = info?[NSAppleScript.errorNumber] as? Int ?? 0
            let message = code == -1743
                ? "Clean My Crap isn't allowed to ask Finder for help. Turn it on in System Settings → Privacy & Security → Automation."
                : (info?[NSAppleScript.errorMessage] as? String ?? "Finder couldn't move it to the Trash.")
            throw NSError(domain: "Finder", code: code, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    /// The underlying cause, for the report: "Operation not permitted (NSCocoaErrorDomain 513)".
    static func reason(_ error: Error) -> String {
        let e = error as NSError
        let root = (e.userInfo[NSUnderlyingErrorKey] as? NSError) ?? e
        return "\(root.localizedDescription) [\(root.domain) \(root.code)]"
    }

    /// Never touch anything outside the home folder, or the home folder's top level itself.
    private static func isSafeTarget(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let home = FS.home.standardizedFileURL.path
        guard path.hasPrefix(home + "/") else { return false }
        let depth = path.dropFirst(home.count).split(separator: "/").count
        return depth >= 2
    }
}
