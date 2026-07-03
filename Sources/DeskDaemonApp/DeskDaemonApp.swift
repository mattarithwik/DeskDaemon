import DeskDaemonCore
import SwiftUI

@main
struct DeskDaemonApp: App {
    @StateObject private var controller = AppController()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(controller)
        } label: {
            Label("Desk Daemon", systemImage: controller.isCaptureRunning ? "hand.raised.fill" : "hand.raised")
        }
        .menuBarExtraStyle(.window)

        Window("Desk Daemon Settings", id: "settings") {
            SettingsView()
                .environmentObject(controller)
                .frame(minWidth: 760, minHeight: 560)
        }

        Window("Desk Daemon Diagnostics", id: "diagnostics") {
            DiagnosticsView()
                .environmentObject(controller)
                .frame(minWidth: 720, minHeight: 460)
        }
    }
}
