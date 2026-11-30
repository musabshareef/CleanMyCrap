import SwiftUI
import CrapCore

/// The Crap Map: the disk map, and where you are in it.
@MainActor
@Observable
final class SpaceModel {
    enum Phase { case idle, scanning, ready }

    var phase: Phase = .idle
    private(set) var root: SpaceNode?
    private(set) var current: SpaceNode?
    var selection: SpaceNode.ID?
    /// Some folders were skipped for want of Full Disk Access.
    private(set) var skippedProtected = false
    private(set) var scannedAt: Date?

    // While scanning
    private(set) var filesSeen = 0
    private(set) var folderNow = ""

    /// Nodes are plain classes (a map can hold hundreds of thousands); this ticks whenever one changes,
    /// so views that read it redraw.
    private(set) var revision = 0

    private var task: Task<Void, Never>?
    private var progress: SpaceProgress?

    var selected: SpaceNode? {
        guard let selection, let current else { return nil }
        return current.children.first { $0.id == selection }
    }

    func scan() {
        task?.cancel()
        phase = .scanning
        filesSeen = 0
        folderNow = ""
        selection = nil
        self.progress?.cancel()
        let progress = SpaceProgress()
        self.progress = progress
        let ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                self?.filesSeen = progress.files
                self?.folderNow = progress.folder
            }
        }
        task = Task {
            // Keep App Nap from throttling the walk when the window isn't in front (3 minutes instead of 30 s).
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Mapping the disk")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let (root, skipped) = await Task.detached(priority: .userInitiated) {
                await SpaceScanner.scanDisk(progress: progress)
            }.value
            ticker.cancel()
            guard !Task.isCancelled, !progress.isCancelled else { return }
            self.root = root
            self.current = root
            self.skippedProtected = skipped
            self.scannedAt = .now
            self.phase = .ready
            self.revision += 1
        }
    }

    func cancel() {
        progress?.cancel()
        task?.cancel()
        phase = root == nil ? .idle : .ready
    }

    // MARK: Moving around

    func open(_ node: SpaceNode) {
        guard node.canOpen else { return }
        current = node
        selection = nil
    }

    func up() {
        guard let parent = current?.parent else { return }
        let from = current
        current = parent
        selection = from?.id
    }

    var canGoUp: Bool { current?.parent != nil }

    // MARK: Tossing

    /// Only things inside your home folder go to the Trash from here. Apps go through Evict, so their
    /// leftovers leave with them. macOS and mystery space are not ours to touch.
    func canToss(_ node: SpaceNode?) -> Bool {
        guard let node, let url = node.url, !node.isApp else { return false }
        switch node.kind {
        case .mystery, .smallStuff: return false
        default: break
        }
        let home = FS.home.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(home) && path.dropFirst(home.count).split(separator: "/").count >= 2
    }

    /// Returns an error message, or nil when it's gone.
    func toss(_ node: SpaceNode) async -> String? {
        guard canToss(node) else { return "That one's not ours to toss." }
        let result = await Cleaner.remove(.trash(node.url!), size: node.size)
        if result.freed > 0 || !FileManager.default.fileExists(atPath: node.url!.path) {
            if selection == node.id { selection = nil }
            node.detach()
            revision += 1
        }
        return result.error
    }
}
