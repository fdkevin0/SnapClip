import SwiftUI

@main
struct SnapClipApp: App {
    var body: some Scene {
        Window("SnapClip", id: "main") {
            SettingsView()
                .windowMinimizeBehavior(.disabled)
        }
        .windowResizability(.contentSize)
    }
}

private struct SettingsView: View {
    @Environment(\.openURL) private var openURL
    @State private var settings = SnapClip.Settings.load()

    var body: some View {
        Form {
            Section {
                Picker("Resolution", selection: $settings.resolution) {
                    ForEach(SnapClip.Resolution.allCases) { resolution in
                        Text(resolution.displayName).tag(resolution)
                    }
                }

                Picker("RAW Files", selection: $settings.rawMode) {
                    ForEach(SnapClip.RAWMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            } footer: {
                Text(rawModeNote)
            }

            Section("Finder Quick Action") {
                LabeledContent("Copy as Image") {
                    Button("Open Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                            openURL(url)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 440)
        .onChange(of: settings) { _, updated in
            updated.save()
        }
    }

    private var rawModeNote: String {
        switch settings.rawMode {
        case .previewOnly:
            "Uses the embedded preview; decodes full RAW only if unavailable."
        case .previewFirst:
            "Uses the embedded preview when it meets the target size; otherwise decodes full RAW."
        case .fullRAW:
            "Always decodes the full RAW image."
        }
    }
}
