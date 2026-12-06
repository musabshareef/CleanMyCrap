import SwiftUI
import WidgetKit
import CrapCore

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable { case welcome, scanning, results, cleaning }
    enum Section: String, Hashable { case crap, apps, map }

    /// One model for the whole app, so the Dock icon can hand over dropped apps.
    static let shared = AppModel()

    var section: Section = .crap
    let apps = AppsModel()
    let space = SpaceModel()
    var dropTargeted = false
    /// The permissions sheet: on first launch, and from Clean My Crap → Permissions….
    var showOnboarding = OnboardingView.shouldShow

    var phase: Phase = .welcome
    var disk = DiskInfo.current()

    // Scanning
    var categories: [CleanupCategory] = []
    var finishedRules: Set<String> = []
    var foundSoFar: Int64 = 0
    var needsFullDiskAccess = false

    // Cleaning
    var cleanProgress: Double = 0
    var cleanStatus = ""
    var report: CleanReport?
    /// The report sheet after a flush.
    var showReport = false

    var scanProgress: Double { Double(finishedRules.count) / Double(Rules.all.count) }
    var totalFound: Int64 { categories.reduce(0) { $0 + $1.totalSize } }
    var selectedSize: Int64 { categories.reduce(0) { $0 + $1.selectedSize } }
    var selectedCount: Int { categories.reduce(0) { $0 + $1.selectedCount } }

    func categories(for risk: Risk) -> [CleanupCategory] { categories.filter { $0.risk == risk } }
    func total(for risk: Risk) -> Int64 { categories(for: risk).reduce(0) { $0 + $1.totalSize } }
    func selected(for risk: Risk) -> Int64 { categories(for: risk).reduce(0) { $0 + $1.selectedSize } }

    func select(_ risk: Risk, _ on: Bool) {
        withAnimation(.snappy) { categories(for: risk).forEach { $0.setAll(on) } }
    }

    func selectOnlySafe() {
        withAnimation(.snappy) { categories.forEach { $0.setAll($0.risk == .safe) } }
    }

    func selectAll(_ on: Bool) {
        withAnimation(.snappy) { categories.forEach { $0.setAll(on) } }
    }

    // MARK: Scan

    func scan() async {
        // Keep App Nap from throttling the scan when the window isn't in front.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Looking for crap")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        phase = .scanning
        categories = []
        finishedRules = []
        foundSoFar = 0
        report = nil
        disk = .current()
        Docker.reset()
        needsFullDiskAccess = !(await Task.detached { FS.canList(FS.url(".Trash")) }.value)

        await withTaskGroup(of: (Rule, [Found]).self) { group in
            for rule in Rules.all {
                group.addTask { (rule, await rule.scan()) }
            }
            var everythingElse: [Found] = []
            var bigStuff: (Rule, [Found])?
            for await (rule, items) in group {
                // The Big Stuff waits for the rest, so it can skip whatever they already found.
                if rule.id == BigStuff.ruleID {
                    bigStuff = (rule, items)
                } else {
                    everythingElse += items
                    add(rule, items)
                }
                if group.isEmpty, let (rule, items) = bigStuff {
                    add(rule, BigStuff.dedupe(items, against: everythingElse))
                    bigStuff = nil
                }
            }
            if let (rule, items) = bigStuff { add(rule, BigStuff.dedupe(items, against: everythingElse)) }
        }
        phase = .results
        updateWidgets()
    }

    /// Leaves the widgets a note about what's still lying around, and pokes them to read it.
    private func updateWidgets() {
        var snapshot = WidgetSnapshot()
        snapshot.sniffed = .now
        snapshot.totals = Risk.allCases.map { total(for: $0) }
        snapshot.piles = categories.sorted { $0.totalSize > $1.totalSize }.prefix(WidgetSnapshot.maxPiles)
            .map { .init(id: $0.id, name: $0.name, icon: $0.icon, risk: $0.risk, size: $0.totalSize) }
        Task.detached(priority: .utility) {
            snapshot.save()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func add(_ rule: Rule, _ items: [Found]) {
        let category = CleanupCategory(rule: rule, found: items)
        withAnimation(.snappy) {
            finishedRules.insert(rule.id)
            foundSoFar += category.totalSize
        }
        // Show up in the sidebar as soon as they're found.
        if !category.items.isEmpty && category.totalSize >= rule.minTotal {
            let at = categories.firstIndex { ($0.risk, -$0.totalSize) > (category.risk, -category.totalSize) }
            withAnimation(.snappy) { categories.insert(category, at: at ?? categories.endIndex) }
        }
    }

    // MARK: Flush

    func flush() async {
        let work = categories.flatMap { c in c.items.filter(\.isSelected).map { (category: c, item: $0) } }
        guard !work.isEmpty else { return }
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Flushing crap")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let before = DiskInfo.current().free
        phase = .cleaning
        cleanProgress = 0

        var freed: Int64 = 0
        var flushed: Set<CleanupItem.ID> = []
        var failures: [CleanReport.Failure] = []
        var movedToTrash = false
        var touchedDocker = false

        for (i, entry) in work.enumerated() {
            cleanStatus = entry.item.name
            let result = await Cleaner.remove(entry.item.removal, size: entry.item.size)
            freed += result.freed
            if result.freed > 0, entry.item.removal.isTrash { movedToTrash = true }
            if entry.category.id.hasPrefix("docker") { touchedDocker = true }
            if let error = result.error {
                failures.append(.init(name: entry.item.name, reason: error))
            } else {
                flushed.insert(entry.item.id)
            }
            withAnimation(.smooth) { cleanProgress = Double(i + 1) / Double(work.count) }
        }

        disk = .current()
        report = CleanReport(freed: freed, itemCount: work.count, freeBefore: before, freeAfter: disk.free,
                             failures: failures, movedToTrash: movedToTrash, touchedDocker: touchedDocker)
        try? await Task.sleep(for: .milliseconds(400))
        // What's gone is gone from the list too.
        for c in categories { c.items.removeAll { flushed.contains($0.id) } }
        categories.removeAll { $0.items.isEmpty }
        phase = .results
        showReport = true
        updateWidgets()
    }

    /// Apps dragged onto the window or the Dock icon: off to the Apps side.
    func evict(_ urls: [URL]) -> Bool {
        guard let app = urls.first(where: { $0.pathExtension == "app" }) else { return false }
        section = .apps
        Task {
            await apps.loadIfNeeded()
            apps.open(app)
        }
        return true
    }

    /// A click on a widget: cleanmycrap://crap shows the results, cleanmycrap://sniff also starts a sniff.
    func open(_ link: URL) {
        guard link.scheme == "cleanmycrap" else { return }
        if link.host() == "sniff" { sniffFromOutside() } else { section = .crap }
    }

    /// A sniff asked for from outside the window: a widget, or the Sniff button in Control Center.
    /// Does nothing if one is already running, or a flush is.
    func sniffFromOutside() {
        section = .crap
        guard phase == .welcome || phase == .results else { return }
        Task { await scan() }
    }
}
