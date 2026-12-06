import AppIntents

/// What the Sniff button in Control Center runs (the control itself lives in Sources/CrapWidgets/SniffControl.swift,
/// with a matching do-nothing copy of this type). Also shows up in Shortcuts and Spotlight.
struct SniffIntent: AppIntent {
    static let title: LocalizedStringResource = "Sniff Out the Crap"
    static let description = IntentDescription("Opens Clean My Crap and starts sniffing.")
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.sniffFromOutside()
        return .result()
    }
}
