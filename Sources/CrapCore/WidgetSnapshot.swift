import Foundation

/// What the widgets know: what the last sniff found, minus whatever's been flushed since.
/// The app writes it; the widget extension (sandboxed, so it can't scan anything itself) only reads it.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    /// One category of crap ("Xcode DerivedData").
    public struct Pile: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var icon: String
        public var risk: Int
        public var size: Int64

        public init(id: String, name: String, icon: String, risk: Risk, size: Int64) {
            self.id = id; self.name = name; self.icon = icon; self.risk = risk.rawValue; self.size = size
        }

        public var riskLevel: Risk { Risk(rawValue: risk) ?? .high }
    }

    /// When the last sniff finished. Nil until there's been one.
    public var sniffed: Date?
    /// Crap still lying around, by risk (Risk.rawValue order: safe, low, high).
    public var totals: [Int64] = [0, 0, 0]
    /// The biggest categories still lying around, biggest first.
    public var piles: [Pile] = []
    public static let maxPiles = 8

    public init() {}

    /// Lenient, so a snapshot left by an older version of the app still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sniffed = try c.decodeIfPresent(Date.self, forKey: .sniffed)
        totals = try c.decodeIfPresent([Int64].self, forKey: .totals) ?? [0, 0, 0]
        piles = try c.decodeIfPresent([Pile].self, forKey: .piles) ?? []
    }

    public var total: Int64 { totals.reduce(0, +) }
    public func total(for risk: Risk) -> Int64 { totals.indices.contains(risk.rawValue) ? totals[risk.rawValue] : 0 }

    // MARK: Storage

    /// The real home folder, even from inside the widget's sandbox (where NSHomeDirectory is its container).
    private static var realHome: URL {
        if let dir = getpwuid(getuid())?.pointee.pw_dir { return URL(fileURLWithPath: String(cString: dir)) }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// Home-relative, and matched by the widget's read-only sandbox exception (Resources/Widgets.entitlements).
    public static let folder = "Library/Application Support/Clean My Crap"
    public static var fileURL: URL { realHome.appending(path: folder).appending(path: "widget.json") }

    public static func load() -> WidgetSnapshot {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return WidgetSnapshot() }
        return snapshot
    }

    public func save() {
        let url = Self.fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
