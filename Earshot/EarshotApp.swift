import AppKit
import EarshotKit
import SwiftUI
import UserNotifications

@main
struct EarshotApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        model.start()
        _model = State(initialValue: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView().environment(model)
        } label: {
            MenuBarLabel(symbol: menuBarSymbol).environment(model)
        }
        .menuBarExtraStyle(.window)

        Window("Earshot", id: "main") {
            MainWindow().environment(model).showsInDock(model)
        }
        .defaultSize(width: 920, height: 640)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView().environment(model).showsInDock(model)
        }

        #if DEBUG
        // The menu panel as a plain window, for screenshots (EARSHOT_OPEN=menu).
        Window("Earshot: меню", id: "menu-preview") {
            MenuView().environment(model).fixedSize()
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        #endif
    }

    private var menuBarSymbol: String {
        switch model.engine {
        case .listening: model.captureProblems.isEmpty ? "ear.badge.waveform" : "ear.trianglebadge.exclamationmark"
        case .failed: "ear.trianglebadge.exclamationmark"
        default: "ear"
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Launching Earshot again (Finder, Spotlight, `open`) while it runs shows the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        NotificationCenter.default.post(name: .showMainWindow, object: nil)
        return true
    }

    /// Clicking the workday summary opens it in "Спросить".
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run {
            NotificationCenter.default.post(name: .showMainWindow, object: nil, userInfo: ["page": "ask"])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

extension View {
    func showsInDock(_ model: AppModel) -> some View {
        onAppear { model.windowOpened() }.onDisappear { model.windowClosed() }
    }
}

extension Notification.Name {
    static let showMainWindow = Notification.Name("one.vano.Earshot.showMainWindow")
}

/// The status bar icon. It lives as long as the app, so it also opens windows on request.
private struct MenuBarLabel: View {
    let symbol: String
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Image(systemName: symbol)
            .onReceive(NotificationCenter.default.publisher(for: .showMainWindow)) { notification in
                if notification.userInfo?["page"] as? String == "ask" { model.page = .ask }
                NSApp.activate()
                openWindow(id: "main")
            }
            #if DEBUG
            .task {
                switch ProcessInfo.processInfo.environment["EARSHOT_OPEN"] {
                case "main": openWindow(id: "main")
                case "menu": openWindow(id: "menu-preview")
                case "settings": openSettings()
                default: return
                }
                NSApp.activate()
            }
            #endif
    }
}
