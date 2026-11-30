import Foundation

// MARK: - The Crap Map: where did it all go?

/// One box on the disk map: a folder, a file, an app bundle, or a pile of things too small to draw.
/// Built off the main actor, then only read (and trimmed when you toss something) on it.
public final class SpaceNode: Identifiable, @unchecked Sendable {
    public enum Kind: Sendable, Equatable {
        case folder, file, package
        /// Everything in a folder that's too small to get its own box.
        case smallStuff(count: Int)
        /// Space we can't account for: macOS itself, other users, places we weren't allowed into.
        case mystery
    }

    public var id: ObjectIdentifier { ObjectIdentifier(self) }
    /// The file name, or a label for boxes that aren't one file ("Tiny crap (12 things)").
    public let name: String
    /// Set only where the path can't be rebuilt from the parent (the roots, and renamed top-level boxes).
    /// Everyone else works it out on demand: a full disk map holds a lot of boxes.
    private let fixedURL: URL?
    public let kind: Kind
    public private(set) var size: Int64
    /// Biggest first.
    public private(set) var children: [SpaceNode]
    public private(set) weak var parent: SpaceNode?

    init(name: String, url: URL?, kind: Kind, size: Int64, children: [SpaceNode] = []) {
        self.name = name
        self.fixedURL = url
        self.kind = kind
        self.size = size
        self.children = children.sorted { $0.size > $1.size }
        for c in self.children { c.parent = self }
    }

    public var url: URL? {
        switch kind {
        case .mystery, .smallStuff: return nil
        default: return fixedURL ?? parent?.url?.appending(path: name)
        }
    }

    public var isFolder: Bool { kind == .folder }
    public var canOpen: Bool { kind == .folder && !children.isEmpty }
    public var isApp: Bool { kind == .package && url?.pathExtension == "app" }

    /// Root first, self last.
    public var path: [SpaceNode] {
        var out: [SpaceNode] = [self]
        var p = parent
        while let n = p { out.insert(n, at: 0); p = n.parent }
        return out
    }

    /// Takes a node out of the map (after it went to the Trash) and shrinks every folder above it.
    public func detach() {
        guard let parent else { return }
        parent.children.removeAll { $0 === self }
        var p: SpaceNode? = parent
        while let n = p { n.size -= size; p = n.parent }
        self.parent = nil
    }

    /// Re-sorts after a change, so the biggest stay first.
    func resort() { children.sort { $0.size > $1.size } }
}

/// Live counters while the walk runs, read from the main actor on a timer. Also how you stop it.
public final class SpaceProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _files = 0
    private var _folder = ""
    private var _cancelled = false

    public init() {}

    public var files: Int { lock.withLock { _files } }
    public var folder: String { lock.withLock { _folder } }
    public var isCancelled: Bool { lock.withLock { _cancelled } }
    public func cancel() { lock.withLock { _cancelled = true } }

    func add(_ n: Int, in folder: URL) {
        lock.withLock {
            _files += n
            _folder = FS.pretty(folder)
        }
    }
}

public enum SpaceScanner {
    /// Smaller than this and you don't get your own box.
    public static let boxMin: Int64 = 1 << 20

    /// Places that pop a privacy prompt per app without Full Disk Access. We skip them quietly instead,
    /// and their space shows up as mystery space.
    static let protectedPaths: [String] = [
        ".Trash", "Library/Containers", "Library/Group Containers", "Library/Daemon Containers",
        "Library/Mail", "Library/Messages", "Library/Safari", "Library/Cookies", "Library/HomeKit",
        "Library/IdentityServices", "Library/Suggestions", "Library/Calendars", "Library/Reminders",
        "Library/Biome", "Library/DuetExpertCenter", "Library/Accounts", "Library/Sharing",
        "Library/PersonalizationPortrait", "Library/Trial", "Library/Metadata/CoreSpotlight",
        "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
        "Library/Application Support/CallHistoryTransactions", "Library/Application Support/com.apple.TCC",
        "Library/Application Support/Knowledge", "Library/Application Support/FaceTime",
        "Library/Application Support/com.apple.sharedfilelist",
        "Pictures/Photos Library.photoslibrary",
    ]

    /// The whole disk: your home folder, the Applications folder, and whatever's left as mystery space.
    public static func scanDisk(progress: SpaceProgress = SpaceProgress()) async -> (root: SpaceNode, skippedProtected: Bool) {
        await offPool {
            let fda = FS.hasFullDiskAccess
            let skip = fda ? Set<String>() : Set(protectedPaths.map { FS.url($0).path })
            let tops = [(FS.home, "Home (\(FS.home.lastPathComponent))", skip),
                        (URL(fileURLWithPath: "/Applications"), "Applications", Set<String>())]
            var nodes = [SpaceNode?](repeating: nil, count: tops.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: tops.count) { i in
                let (url, name, skip) = tops[i]
                let n = folder(url, name: name, depth: 0, skip: skip, progress: progress)
                lock.withLock { nodes[i] = n }
            }
            let (h, a) = (nodes[0]!, nodes[1]!)
            let disk = DiskInfo.current()
            let volume = (try? FS.home.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? "Macintosh HD"
            var kids = [h, a]
            let mystery = disk.used - h.size - a.size
            if mystery > boxMin {
                kids.append(SpaceNode(name: "macOS & Mystery Crap", url: nil, kind: .mystery, size: mystery))
            }
            let root = SpaceNode(name: volume, url: URL(fileURLWithPath: "/"), kind: .folder,
                                 size: kids.reduce(0) { $0 + $1.size }, children: kids)
            return (root, !fda)
        }
    }

    /// One folder, all the way down.
    public static func scan(_ url: URL, progress: SpaceProgress = SpaceProgress()) async -> SpaceNode {
        await offPool {
            let skip = FS.hasFullDiskAccess ? Set<String>() : Set(protectedPaths.map { FS.url($0).path })
            return folder(url, name: FileManager.default.displayName(atPath: url.path), depth: 0, skip: skip, progress: progress)
        }
    }

    /// The walk is hours of blocking file-system calls in CPU terms. On Swift's small cooperative pool
    /// it would starve every other task in the app (progress timers included), so it runs on GCD.
    private static func offPool<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) }
        }
    }

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isVolumeKey,
                                                 .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

    /// The first couple of levels fan out across cores; below that, each branch walks on its own thread.
    /// Each folder drains its own autorelease pool: Foundation's URL objects otherwise pile up for the
    /// whole walk (hundreds of MB on a full disk).
    private static func folder(_ url: URL, name: String, depth: Int, skip: Set<String>,
                               progress: SpaceProgress) -> SpaceNode {
        autoreleasepool {
            // Only the top keeps its URL; everything below rebuilds its path from its parent.
            let fixed = depth == 0 ? url : nil
            guard !progress.isCancelled,
                  let entries = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys) else {
                return SpaceNode(name: name, url: fixed, kind: .folder, size: 0)
            }
            var kids: [SpaceNode] = []
            var subfolders: [URL] = []
            for e in entries {
                guard let v = try? e.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
                if v.isDirectory == true {
                    // Other disks mounted inside this one (a connected iPhone's DeviceFS, a disk image)
                    // aren't this disk's space.
                    if skip.contains(e.path) || v.isVolume == true { continue }
                    if v.isPackage == true {
                        progress.add(0, in: e)  // Xcode.app alone is 400k files: say what we're weighing.
                        kids.append(SpaceNode(name: e.lastPathComponent, url: nil, kind: .package, size: FS.size(of: e)))
                    } else {
                        subfolders.append(e)
                    }
                } else {
                    kids.append(SpaceNode(name: e.lastPathComponent, url: nil, kind: .file,
                                          size: Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)))
                }
            }
            progress.add(entries.count, in: url)

            if depth < 2 && subfolders.count > 1 {
                var subs = [SpaceNode?](repeating: nil, count: subfolders.count)
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: subfolders.count) { i in
                    let f = subfolders[i]
                    let n = folder(f, name: f.lastPathComponent, depth: depth + 1, skip: skip, progress: progress)
                    lock.withLock { subs[i] = n }
                }
                kids += subs.compactMap { $0 }
            } else {
                for f in subfolders {
                    kids.append(folder(f, name: f.lastPathComponent, depth: depth + 1, skip: skip, progress: progress))
                }
            }
            return pack(name: name, url: fixed, kids: kids)
        }
    }

    /// Small things get swept into one pile, so a home folder with a million files stays a few MB of map.
    private static func pack(name: String, url: URL?, kids: [SpaceNode]) -> SpaceNode {
        let total = kids.reduce(Int64(0)) { $0 + $1.size }
        let keep = kids.filter { $0.size >= boxMin }
        let small = kids.filter { $0.size < boxMin && $0.size > 0 }
        var children = keep
        if !small.isEmpty {
            children.append(small.count == 1
                ? SpaceNode(name: small[0].name, url: nil, kind: small[0].kind, size: small[0].size)
                : SpaceNode(name: "Tiny crap (\(small.count) things)", url: nil, kind: .smallStuff(count: small.count),
                            size: small.reduce(0) { $0 + $1.size }))
        }
        return SpaceNode(name: name, url: url, kind: .folder, size: total, children: children)
    }
}

// MARK: - The Big Stuff

/// Huge files, and big ones nobody has touched in a year, anywhere in your home folder.
public enum BigStuff {
    public static let ruleID = "big-stuff"
    public static let huge: Int64 = 500 << 20
    public static let old: Int64 = 100 << 20
    public static let oldAfterDays = 365

    /// Never look in here: other rules cover these, or touching them breaks things.
    static let skipNames: Set<String> = ["Library", "Applications", "node_modules", "Pods", "DerivedData"]

    public static func scan() async -> [Found] {
        await Task.detached(priority: .utility) { find() }.value
    }

    static func find() -> [Found] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isPackageKey, .isVolumeKey, .totalFileAllocatedSizeKey,
                                      .contentModificationDateKey, .contentAccessDateKey]
        guard let walker = FileManager.default.enumerator(at: FS.home, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                          errorHandler: { _, _ in true }) else { return [] }
        let cutoff = Date.now.addingTimeInterval(-Double(oldAfterDays) * 86_400)
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .full
        var out: [Found] = []
        while let url = autoreleasepool(invoking: { walker.nextObject() as? URL }) {
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isDirectory == true {
                if skipNames.contains(url.lastPathComponent) || v.isVolume == true { walker.skipDescendants() }
                continue
            }
            guard v.isRegularFile == true else { continue }
            let size = Int64(v.totalFileAllocatedSize ?? 0)
            guard size >= old else { continue }
            let touched = max(v.contentModificationDate ?? .distantPast, v.contentAccessDate ?? .distantPast)
            let stale = touched < cutoff
            guard size >= huge || stale else { continue }
            let when = touched == .distantPast ? nil
                : stale ? "Untouched for \(fmt.localizedString(for: touched, relativeTo: .now).replacingOccurrences(of: " ago", with: ""))"
                : "Touched \(fmt.localizedString(for: touched, relativeTo: .now))"
            let folder = FS.pretty(url.deletingLastPathComponent())
            out.append(Found(name: url.lastPathComponent, detail: [when, folder].compactMap { $0 }.joined(separator: " · "),
                             size: size, removal: .trash(url)))
        }
        return out
    }

    /// Drops anything another category already found (that dmg is an Old Installer, that recording is
    /// a Screenshot), so nothing shows up twice.
    public static func dedupe(_ found: [Found], against others: [Found]) -> [Found] {
        let taken = Set(others.flatMap(\.removal.urls).map(\.standardizedFileURL.path))
        guard !taken.isEmpty else { return found }
        return found.filter { f in
            guard var path = f.removal.url?.standardizedFileURL.path else { return true }
            while path.count > 1 {
                if taken.contains(path) { return false }
                path = (path as NSString).deletingLastPathComponent
            }
            return true
        }
    }
}
