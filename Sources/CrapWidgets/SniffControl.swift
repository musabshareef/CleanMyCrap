import WidgetKit
import SwiftUI
import AppIntents

/// A Sniff button for Control Center and the menu bar.
struct SniffControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.cleanmycrap.app.sniff") {
            ControlWidgetButton(action: SniffIntent()) {
                // "crap" is the app icon as a symbol: Resources/Widgets.xcassets.
                Label("Sniff Out the Crap", image: "crap")
            }
        }
        .displayName("Sniff Out the Crap")
        .description("Opens Clean My Crap and starts sniffing.")
    }
}

/// The app has its own copy of this (Sources/CleanMyCrap/SniffIntent.swift), and that's the one that runs:
/// the intent opens the app, and the app does the sniffing. Keep the two type names the same.
struct SniffIntent: AppIntent {
    static let title: LocalizedStringResource = "Sniff Out the Crap"
    static let description = IntentDescription("Opens Clean My Crap and starts sniffing.")
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult { .result() }
}
