// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import SwiftUI

@main
struct AudioScopeApp: App {
    @State private var model: AppModel

    init() {
        let model = AppModel()
        model.start()
        _model = State(initialValue: model)
    }

    var body: some Scene {
        Window("AudioScope", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 1180, minHeight: 720)
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About AudioScope") {
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: "AudioScope",
                        .credits: NSAttributedString(
                            string: "Native macOS audio observability.\nCopyright © 2026 Harinarayanan R. All rights reserved.",
                            attributes: [.font: NSFont.systemFont(ofSize: 11)]
                        )
                    ])
                }
            }
            CommandMenu("Capture") {
                Button(model.capture.isRunning ? "Stop Capture" : "Start Capture") { model.toggleCapture() }
                    .keyboardShortcut("k", modifiers: .command)
                Button("Tap System Mix") { model.tapSystemMix() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                Button("Reset Statistics") { model.capture.resetStatistics() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Button(model.sessions.isRecording ? "Stop Recording" : "Start Recording") { model.toggleRecording() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            Text(model.menuBarTitle)
        }
        .menuBarExtraStyle(.window)
    }
}
