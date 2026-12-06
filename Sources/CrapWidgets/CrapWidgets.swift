import WidgetKit
import SwiftUI
import CrapCore

@main
struct CrapWidgets: WidgetBundle {
    var body: some Widget {
        CrapMeterWidget()
        CrapReportWidget()
        OffendersWidget()
        SniffControl()
    }
}

// MARK: - Timeline

struct CrapEntry: TimelineEntry {
    var date: Date
    var disk: DiskInfo
    var snapshot: WidgetSnapshot

    static var now: CrapEntry { CrapEntry(date: .now, disk: .current(), snapshot: .load()) }

    /// For the widget gallery, and for the moment before the real numbers load.
    static var sample: CrapEntry {
        var s = WidgetSnapshot()
        s.sniffed = .now.addingTimeInterval(-2 * 3600)
        s.totals = [18_400_000_000, 9_700_000_000, 4_100_000_000]
        s.piles = [
            .init(id: "derived-data", name: "Xcode DerivedData", icon: "hammer.fill", risk: .safe, size: 11_200_000_000),
            .init(id: "project-junk", name: "Project Build Junk", icon: "folder.fill.badge.gearshape", risk: .low, size: 6_300_000_000),
            .init(id: "caches", name: "App Caches", icon: "archivebox.fill", risk: .safe, size: 5_100_000_000),
            .init(id: "old-downloads", name: "Forgotten Downloads", icon: "tray.and.arrow.down.fill", risk: .high, size: 4_100_000_000),
            .init(id: "package-caches", name: "Package Manager Caches", icon: "cube.box.fill", risk: .low, size: 3_400_000_000),
            .init(id: "logs", name: "Log Files", icon: "doc.text.fill", risk: .safe, size: 2_100_000_000),
        ]
        return CrapEntry(date: .now, disk: DiskInfo(total: 494_000_000_000, free: 61_000_000_000), snapshot: s)
    }
}

struct CrapProvider: TimelineProvider {
    func placeholder(in context: Context) -> CrapEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (CrapEntry) -> Void) {
        completion(context.isPreview ? .sample : .now)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CrapEntry>) -> Void) {
        // The app reloads us after every sniff and flush. In between, free space drifts on its own.
        completion(Timeline(entries: [.now], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

// MARK: - Widgets

struct CrapMeterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CrapMeter", provider: CrapProvider()) { entry in
            CrapMeterView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(Links.url(for: entry.snapshot))
        }
        .configurationDisplayName("Crap-o-Meter")
        .description("How full your Mac is, and how much of that is crap.")
        .supportedFamilies([.systemSmall])
    }
}

struct CrapReportWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CrapReport", provider: CrapProvider()) { entry in
            CrapReportView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(Links.url(for: entry.snapshot))
        }
        .configurationDisplayName("The Crap Report")
        .description("What the last sniff turned up, sorted by how risky it is to flush.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct OffendersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Offenders", provider: CrapProvider()) { entry in
            OffendersView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(Links.url(for: entry.snapshot))
        }
        .configurationDisplayName("Biggest Offenders")
        .description("The piles taking up the most room. Naming and shaming.")
        .supportedFamilies([.systemMedium])
    }
}

/// Where a click on a widget lands. The app handles these in AppDelegate.
enum Links {
    static func url(for snapshot: WidgetSnapshot) -> URL {
        // Never sniffed? A click starts one. Otherwise it just opens the results.
        URL(string: snapshot.sniffed == nil ? "cleanmycrap://sniff" : "cleanmycrap://crap")!
    }
}

// MARK: - Looks

/// Same sunset as the app (Brand in the app target).
enum Sunset {
    static let peach = Color(red: 1.00, green: 0.70, blue: 0.42)
    static let pink = Color(red: 0.94, green: 0.31, blue: 0.48)

    static func bar(_ disk: DiskInfo) -> [Color] {
        disk.usedFraction > 0.9 ? [.orange, .red] : [peach, pink]
    }
}

extension Risk {
    var color: Color {
        switch self {
        case .safe: .green
        case .low: .orange
        case .high: .red
        }
    }
}

enum Quip {
    static func waiting(_ bytes: Int64) -> String {
        switch bytes {
        case ..<(1 << 30): "Pretty clean in here."
        case ..<(10 << 30): "A respectable pile."
        case ..<(50 << 30): "That's a lot of crap."
        default: "Mostly crap, honestly."
        }
    }
}

// MARK: - Crap-o-Meter (small)

struct CrapMeterView: View {
    var entry: CrapEntry

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 9)
                Circle()
                    .trim(from: 0, to: max(entry.disk.usedFraction, 0.02))
                    .stroke(AngularGradient(colors: Sunset.bar(entry.disk), center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(360 * entry.disk.usedFraction)),
                            style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
                VStack(spacing: 0) {
                    Text(entry.disk.free.bytes)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text("free")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
            }
            Group {
                if entry.snapshot.sniffed == nil {
                    Text("Click to sniff")
                } else if entry.snapshot.total < (1 << 20) {
                    Text("No crap. Suspicious.")
                } else {
                    Text("\(entry.snapshot.total.bytes) of crap")
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }
}

// MARK: - The Crap Report (medium, and large with the biggest offenders underneath)

struct CrapReportView: View {
    @Environment(\.widgetFamily) private var family
    var entry: CrapEntry

    var body: some View {
        if let sniffed = entry.snapshot.sniffed {
            if family == .systemLarge {
                VStack(alignment: .leading, spacing: 12) {
                    report(sniffed).frame(height: 132)
                    Divider()
                    OffenderList(piles: entry.snapshot.piles, limit: 7)
                    Spacer(minLength: 0)
                }
            } else {
                report(sniffed)
            }
        } else {
            Unsniffed(disk: entry.disk)
        }
    }

    private func report(_ sniffed: Date) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.snapshot.total.bytes)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .widgetAccentable()
                Text(Quip.waiting(entry.snapshot.total))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text("Sniffed \(sniffed.formatted(.relative(presentation: .named)))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                DiskBar(disk: entry.disk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 9) {
                ForEach(Risk.allCases) { risk in
                    TierRow(risk: risk, size: entry.snapshot.total(for: risk), of: entry.snapshot.totals.max() ?? 0)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Before the first sniff. A click starts one.
struct Unsniffed: View {
    var disk: DiskInfo

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Sunset.pink)
                .widgetAccentable()
            Text("Your Mac is full of crap.")
                .font(.system(.headline, design: .rounded))
            Text("Probably. Click to sniff it out.")
                .font(.callout)
                .foregroundStyle(.secondary)
            DiskBar(disk: disk)
                .frame(width: 190)
                .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
    }
}

// MARK: - Biggest Offenders (medium)

struct OffendersView: View {
    var entry: CrapEntry

    var body: some View {
        if entry.snapshot.sniffed == nil {
            Unsniffed(disk: entry.disk)
        } else {
            OffenderList(piles: entry.snapshot.piles, limit: 5)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

struct OffenderList: View {
    var piles: [WidgetSnapshot.Pile]
    var limit: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Biggest Offenders")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .widgetAccentable()
            if piles.isEmpty {
                Text("Nobody to blame. For now.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(piles.prefix(limit)) { pile in
                HStack(spacing: 6) {
                    Image(systemName: pile.icon)
                        .font(.caption)
                        .foregroundStyle(pile.riskLevel.color)
                        .frame(width: 18)
                        .widgetAccentable()
                    Text(pile.name)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(pile.size.bytes)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                .font(.callout)
            }
        }
    }
}

/// Used vs free, like the gauge on the app's welcome screen.
struct DiskBar: View {
    var disk: DiskInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(disk.free.bytes) free")
                    .fontWeight(.semibold)
                    .layoutPriority(1)
                Text("of \(disk.total.bytes)")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(LinearGradient(colors: Sunset.bar(disk), startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(geo.size.width * disk.usedFraction, 6))
                        .widgetAccentable()
                }
            }
            .frame(height: 6)
        }
    }
}

struct TierRow: View {
    var risk: Risk
    var size: Int64
    var of: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: risk.symbol)
                    .foregroundStyle(risk.color)
                    .widgetAccentable()
                Text(risk.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                Text(size.bytes)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .font(.caption2.weight(.medium))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    if size > 0 {
                        Capsule()
                            .fill(risk.color.gradient)
                            .frame(width: max(geo.size.width * Double(size) / Double(max(of, 1)), 5))
                            .widgetAccentable()
                    }
                }
            }
            .frame(height: 5)
        }
    }
}
