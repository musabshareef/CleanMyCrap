import SwiftUI
import CrapCore

/// The two permissions that make Clean My Crap better, what they're for, and a shortcut to each.
/// Shown once on first launch; Clean My Crap → Permissions… brings it back.
@MainActor
@Observable
final class Permissions {
    enum State: Equatable { case unknown, allowed, notYet, denied }

    var fullDiskAccess: State = .unknown
    var finder: State = .unknown

    var allSet: Bool { fullDiskAccess == .allowed && finder == .allowed }

    func refresh() async {
        let (fda, finder) = await Task.detached {
            (FS.hasFullDiskAccess, Self.finderState(ask: false))
        }.value
        self.fullDiskAccess = fda ? .allowed : .notYet
        self.finder = finder
    }

    /// Shows macOS's own "Clean My Crap wants to control Finder" prompt now, rather than in the middle of a flush.
    func askFinder() async {
        let state = await Task.detached { Self.finderState(ask: true) }.value
        finder = state
        if state == .denied { Self.openAutomationSettings() }
    }

    nonisolated private static func finderState(ask: Bool) -> State {
        let finder = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        guard let desc = finder.aeDesc else { return .unknown }
        switch AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notYet
        default: return .unknown  // Finder isn't running, or macOS didn't say.
        }
    }

    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var permissions = Permissions()

    var body: some View {
        VStack(spacing: 22) {
            Mascot(size: 96)
            VStack(spacing: 6) {
                Text("Before we start digging")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text("Clean My Crap works without these, but it finds more and gets stuck less with them. Your stuff never leaves your Mac.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            VStack(spacing: 0) {
                PermissionRow(
                    icon: "lock.open.fill",
                    title: "Full Disk Access",
                    why: "So we can check the Trash, Mail and Messages downloads and other apps' leftovers, and map every corner of your disk.",
                    how: "Turn on Clean My Crap in the list. If it isn't there, drag it in from Applications.",
                    state: permissions.fullDiskAccess,
                    button: "Open Settings"
                ) {
                    Settings.openFullDiskAccess()
                }
                Divider().padding(.leading, 56)
                PermissionRow(
                    icon: "macwindow.on.rectangle",
                    title: "Ask Finder for Help",
                    why: "macOS guards some files, like screen recordings, from every app but Finder. We ask Finder to take those to the Trash, so Put Back still works.",
                    how: permissions.finder == .denied
                        ? "You said no earlier. Turn on Finder under Clean My Crap in Automation settings."
                        : "macOS will ask once. Click OK.",
                    state: permissions.finder,
                    button: permissions.finder == .denied ? "Open Settings" : "Allow"
                ) {
                    if permissions.finder == .denied {
                        Permissions.openAutomationSettings()
                    } else {
                        Task { await permissions.askFinder() }
                    }
                }
            }
            .card(cornerRadius: 14)

            HStack {
                Text("Change these any time in System Settings → Privacy & Security.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(permissions.allSet ? "Let's Go" : "Maybe Later") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(28)
        .frame(width: 580)
        .task {
            // Notice the switch being flipped in System Settings without making anyone click anything.
            while !Task.isCancelled {
                await permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear { UserDefaults.standard.set(true, forKey: OnboardingView.seenKey) }
    }

    static let seenKey = "seenOnboarding"
    static var shouldShow: Bool { !UserDefaults.standard.bool(forKey: seenKey) }
}

private struct PermissionRow: View {
    let icon: String
    let title: String
    let why: String
    let how: String
    let state: Permissions.State
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Brand.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(why)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if state != .allowed {
                    Text(how)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Group {
                if state == .allowed {
                    Label("Allowed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout.weight(.semibold))
                } else {
                    Button(button, action: action)
                        .buttonStyle(.glassProminent)
                        .tint(Brand.accent)
                }
            }
            .frame(minWidth: 110, alignment: .trailing)
            .animation(.snappy, value: state)
        }
        .padding(16)
    }
}
