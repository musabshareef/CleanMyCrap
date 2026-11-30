import SwiftUI
import CrapCore

/// The Crap Map: a map of the disk where big boxes are big crap.
struct SpaceView: View {
    @Environment(AppModel.self) private var model

    var body: some View { SpaceBrowser() }
}

enum Settings {
    static func openFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Before

private struct SpaceWelcome: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "binoculars.fill")
                .font(.system(size: 72))
                .foregroundStyle(Brand.gradient)
            VStack(spacing: 8) {
                Text("Where did it all go?")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text("Map every byte on your Mac and see who's hogging the space. Big boxes are big crap.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }
            DiskGauge(disk: model.disk)
            Button {
                model.space.scan()
            } label: {
                Label("Go Spelunking", systemImage: "flashlight.on.fill")
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            Text("Just looking. Nothing moves until you toss it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SpaceScanning: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let space = model.space
        VStack(spacing: 20) {
            ProgressView()
                .controlSize(.large)
            Text("Rummaging through \(space.filesSeen.formatted()) things…")
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(space.folderNow.isEmpty ? " " : space.folderNow)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)
            Button("Stop") { space.cancel() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - The map

private struct SpaceBrowser: View {
    @Environment(AppModel.self) private var model
    @State private var tossing: SpaceNode?
    @State private var failure: String?

    var body: some View {
        @Bindable var space = model.space
        let _ = space.revision
        let current = space.phase == .ready ? space.current : nil
        let selected = space.selected

        // Same shape in every phase, so the toolbar and the section picker never jump around.
        NavigationSplitView {
            List(selection: $space.selection) {
                if let current {
                    ForEach(current.children) { node in
                        SpaceRow(node: node, of: current.size).tag(node.id)
                    }
                }
            }
            .contextMenu(forSelectionType: SpaceNode.ID.self) { ids in
                if let node = current?.children.first(where: { ids.contains($0.id) }) {
                    menu(for: node)
                }
            } primaryAction: { ids in
                if let node = current?.children.first(where: { ids.contains($0.id) }) { space.open(node) }
            }
            .overlay {
                if current == nil {
                    Text(space.phase == .scanning ? "Measuring…" : "The biggest things show up here.")
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
            .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 400)
        } detail: {
            switch space.phase {
            case .idle: SpaceWelcome()
            case .scanning: SpaceScanning()
            case .ready:
                if let current {
                    VStack(spacing: 0) {
                        Breadcrumbs(current: current)
                        if space.skippedProtected {
                            LockedNote()
                                .padding(.horizontal, 12)
                                .padding(.bottom, 8)
                        }
                        if current.size == 0 {
                            ContentUnavailableView("Spotless", systemImage: "sparkles",
                                                   description: Text("Nothing left in here. Look at you."))
                        } else {
                            Treemap(node: current, revision: space.revision, selection: $space.selection,
                                    open: { space.open($0) }, menu: { AnyView(menu(for: $0)) })
                                .padding([.horizontal, .bottom], 12)
                        }
                    }
                }
            }
        }
        .navigationTitle(current.flatMap { $0.parent == nil ? nil : $0.name } ?? "Crap Map")
        .navigationSubtitle(current.map { "\($0.size.bytes) · \($0.children.count) things" }
            ?? (space.phase == .scanning ? "Measuring everything. Big disks take a minute."
                                         : "\(model.disk.used.bytes) used of \(model.disk.total.bytes)"))
        .toolbar {
            ToolbarItemGroup {
                Button { space.up() } label: {
                    Label("Enclosing Folder", systemImage: "chevron.up")
                }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(!space.canGoUp)
                .help("Go up a folder (⌘↑)")
                Button { space.scan() } label: {
                    Label("Look Again", systemImage: "arrow.clockwise")
                }
                .disabled(space.phase == .scanning)
                .help("Measure everything again")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                if let selected, selected.isApp {
                    Button { evict(selected) } label: {
                        Label("Evict", systemImage: "box.truck.fill").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Brand.accent)
                    .help("Uninstall this app with everything it left around")
                } else {
                    let size = space.canToss(selected) ? selected?.size ?? 0 : 0
                    Button { tossing = selected } label: {
                        Label("Toss \(size > 0 ? size.bytes : "")", systemImage: "trash.fill")
                            .labelStyle(.titleAndIcon)
                            .monospacedDigit()
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Brand.accent)
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(size == 0)
                    .help(tossHelp(selected))
                }
            }
        }
        .alert(tossing.map { "Toss “\($0.name)”?" } ?? "", isPresented: Binding(
            get: { tossing != nil }, set: { if !$0 { tossing = nil } }
        ), presenting: tossing) { node in
            Button("Toss It", role: .destructive) {
                Task { failure = await space.toss(node) }
            }
            Button("Keep It", role: .cancel) {}
        } message: { node in
            Text("\(node.size.bytes) goes to the Trash, so you can fish it back out until you empty it.")
        }
        .alert("Some of it stayed", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder private func menu(for node: SpaceNode) -> some View {
        let space = model.space
        if node.canOpen {
            Button("Look Inside") { space.open(node) }
        }
        if let url = node.url {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        if node.isApp {
            Divider()
            Button("Evict App…") { evict(node) }
        } else if space.canToss(node) {
            Divider()
            Button("Toss It…") { tossing = node }
        }
    }

    private func tossHelp(_ node: SpaceNode?) -> String {
        guard let node else { return "Pick something to toss" }
        if model.space.canToss(node) { return "Move it to the Trash (⌘⌫)" }
        switch node.kind {
        case .mystery: return "macOS keeps this to itself. Nothing to toss here."
        case .smallStuff: return "Too many little things to toss at once. Look in Finder."
        default:
            let home = FS.home.standardizedFileURL.path
            return node.url?.deletingLastPathComponent().standardizedFileURL.path == home
                ? "Folders right in your home folder stay put. Look inside instead."
                : "Only things in your home folder can be tossed from here."
        }
    }

    private func evict(_ node: SpaceNode) {
        if let url = node.url { _ = model.evict([url]) }
    }
}

// MARK: - Sidebar

private struct SpaceRow: View {
    let node: SpaceNode
    let of: Int64

    var body: some View {
        HStack(spacing: 10) {
            SpaceIcon(node: node)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(node.size.bytes)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                GeometryReader { g in
                    Capsule().fill(.quaternary)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Brand.accent.opacity(0.8))
                                .frame(width: max(2, g.size.width * fraction))
                        }
                }
                .frame(height: 3)
            }
        }
        .padding(.vertical, 2)
    }

    private var fraction: CGFloat { of > 0 ? CGFloat(Double(node.size) / Double(of)) : 0 }
}

private struct SpaceIcon: View {
    let node: SpaceNode

    var body: some View {
        switch node.kind {
        case .mystery:
            Image(systemName: "questionmark.square.dashed").font(.title2).foregroundStyle(.secondary)
        case .smallStuff:
            Image(systemName: "square.grid.3x3.fill").font(.title2).foregroundStyle(.tertiary)
        default:
            if let url = node.url {
                Image(nsImage: IconCache.icon(for: url)).resizable()
            } else {
                Image(systemName: "folder.fill").font(.title2)
            }
        }
    }
}

@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for url: URL) -> NSImage {
        if let hit = cache[url.path] { return hit }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        if cache.count > 2_000 { cache.removeAll() }
        cache[url.path] = icon
        return icon
    }
}

private struct LockedNote: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.title2)
                .foregroundStyle(Brand.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Some folders were locked")
                    .font(.callout.weight(.semibold))
                Text("Mail, Messages, the Trash and other apps' data need Full Disk Access. Until then they count as mystery crap.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Open Settings") { Settings.openFullDiskAccess() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .card(cornerRadius: 12)
    }
}

// MARK: - Breadcrumbs

private struct Breadcrumbs: View {
    @Environment(AppModel.self) private var model
    let current: SpaceNode

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(current.path.enumerated()), id: \.element.id) { i, node in
                    if i > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    Button(node.name) { model.space.open(node) }
                        .buttonStyle(.plain)
                        .font(.callout.weight(node === current ? .semibold : .regular))
                        .foregroundStyle(node === current ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - Treemap

/// Squarified treemap (Bruls, Huizing & van Wijk): boxes as close to square as the sizes allow,
/// so even long thin folders stay readable.
enum TreemapLayout {
    static func layout(_ sizes: [Double], in rect: CGRect) -> [CGRect] {
        var out = [CGRect](repeating: .zero, count: sizes.count)
        let total = sizes.reduce(0, +)
        guard total > 0, rect.width > 1, rect.height > 1 else { return out }
        let scale = Double(rect.width * rect.height) / total
        let areas = sizes.map { $0 * scale }
        var r = rect
        var i = 0
        while i < areas.count {
            let side = Double(min(r.width, r.height))
            var j = i + 1
            var sum = areas[i]
            while j < areas.count, worst(areas[i..<j + 1], sum + areas[j], side) <= worst(areas[i..<j], sum, side) {
                sum += areas[j]
                j += 1
            }
            let thickness = CGFloat(sum / side)
            if r.width >= r.height {
                var y = r.minY
                for k in i..<j {
                    let h = CGFloat(areas[k]) / thickness
                    out[k] = CGRect(x: r.minX, y: y, width: thickness, height: h)
                    y += h
                }
                r = CGRect(x: r.minX + thickness, y: r.minY, width: max(r.width - thickness, 0), height: r.height)
            } else {
                var x = r.minX
                for k in i..<j {
                    let w = CGFloat(areas[k]) / thickness
                    out[k] = CGRect(x: x, y: r.minY, width: w, height: thickness)
                    x += w
                }
                r = CGRect(x: r.minX, y: r.minY + thickness, width: r.width, height: max(r.height - thickness, 0))
            }
            i = j
        }
        return out
    }

    /// The worst aspect ratio in a row: what squarifying tries to keep small.
    private static func worst(_ row: ArraySlice<Double>, _ sum: Double, _ side: Double) -> Double {
        guard let mx = row.max(), let mn = row.min(), mn > 0, sum > 0 else { return .infinity }
        let s2 = sum * sum, w2 = side * side
        return max(w2 * mx / s2, s2 / (w2 * mn))
    }
}

private struct Tile {
    var node: SpaceNode
    var rect: CGRect
    var color: Color
    var inner: [(node: SpaceNode, rect: CGRect)]
}

private struct Treemap: View {
    let node: SpaceNode
    let revision: Int
    @Binding var selection: SpaceNode.ID?
    var open: (SpaceNode) -> Void
    var menu: (SpaceNode) -> AnyView
    @State private var hover: (top: SpaceNode, inner: SpaceNode?)?

    static let palette: [Color] = [
        Color(red: 0.94, green: 0.36, blue: 0.45), Color(red: 0.98, green: 0.60, blue: 0.33),
        Color(red: 0.55, green: 0.42, blue: 0.86), Color(red: 0.25, green: 0.62, blue: 0.86),
        Color(red: 0.22, green: 0.70, blue: 0.62), Color(red: 0.90, green: 0.45, blue: 0.70),
        Color(red: 0.85, green: 0.70, blue: 0.25), Color(red: 0.45, green: 0.58, blue: 0.75),
    ]

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { g in
                let tiles = Self.tiles(for: node, in: CGRect(origin: .zero, size: g.size))
                Canvas { ctx, _ in
                    for t in tiles { draw(t, in: &ctx) }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): hover = hit(p, tiles)
                    case .ended: hover = nil
                    }
                }
                .gesture(SpatialTapGesture().onEnded { tap in
                    selection = hit(tap.location, tiles)?.top.id
                })
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                    if let top = hit(tap.location, tiles)?.top { open(top) }
                })
                .contextMenu {
                    if let top = hover?.top { menu(top) }
                }
            }
            HStack(spacing: 6) {
                if let hover {
                    Text(hover.inner.map { "\(hover.top.name) › \($0.name)" } ?? hover.top.name)
                        .lineLimit(1).truncationMode(.middle)
                    Text((hover.inner ?? hover.top).size.bytes)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    Text("Click a box to pick it. Double-click a folder to dive in.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .font(.callout)
            .frame(height: 18)
        }
    }

    private func draw(_ t: Tile, in ctx: inout GraphicsContext) {
        let r = t.rect.insetBy(dx: 1.5, dy: 1.5)
        guard r.width > 1, r.height > 1 else { return }
        let shape = Path(roundedRect: r, cornerRadius: min(7, r.width / 4, r.height / 4))
        let isHover = hover?.top === t.node
        ctx.fill(shape, with: .color(t.color.opacity(isHover ? 1 : 0.88)))
        for (n, ir) in t.inner {
            let rr = ir.insetBy(dx: 1, dy: 1)
            guard rr.width > 1, rr.height > 1 else { continue }
            let p = Path(roundedRect: rr, cornerRadius: min(4, rr.width / 4, rr.height / 4))
            ctx.fill(p, with: .color(.white.opacity(hover?.inner === n ? 0.32 : 0.16)))
        }
        if t.node.id == selection {
            ctx.stroke(shape, with: .color(.primary), lineWidth: 3)
        }
        if r.width > 64 && r.height > 32 {
            let label = Text("\(Text(t.node.name).fontWeight(.semibold))  \(Text(t.node.size.bytes).foregroundStyle(.white.opacity(0.8)))")
                .font(.system(size: 12))
                .foregroundStyle(.white)
            ctx.draw(label, in: CGRect(x: r.minX + 8, y: r.minY + 5, width: r.width - 16, height: 16))
        }
    }

    private func hit(_ p: CGPoint, _ tiles: [Tile]) -> (top: SpaceNode, inner: SpaceNode?)? {
        guard let t = tiles.first(where: { $0.rect.contains(p) }) else { return nil }
        return (t.node, t.inner.first { $0.rect.contains(p) }?.node)
    }

    private static func tiles(for node: SpaceNode, in rect: CGRect) -> [Tile] {
        let kids = node.children.filter { $0.size > 0 }
        let rects = TreemapLayout.layout(kids.map { Double($0.size) }, in: rect)
        return zip(kids, rects).enumerated().map { i, pair in
            let (n, r) = pair
            let color: Color = switch n.kind {
            case .mystery: .gray
            case .smallStuff: Color.gray.opacity(0.55)
            default: palette[i % palette.count]
            }
            // One level deeper inside each folder, under its label.
            var inner: [(SpaceNode, CGRect)] = []
            let body = CGRect(x: r.minX + 5, y: r.minY + 24, width: r.width - 10, height: r.height - 29)
            if n.isFolder, body.width > 40, body.height > 30 {
                let sub = n.children.filter { $0.size > 0 }
                inner = Array(zip(sub, TreemapLayout.layout(sub.map { Double($0.size) }, in: body)))
                    .filter { $0.1.width > 3 && $0.1.height > 3 }
            }
            return Tile(node: n, rect: r, color: color, inner: inner)
        }
    }
}
