import EarshotKit
import SwiftUI

@main
struct EarshotApp: App {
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
            Image(systemName: menuBarSymbol)
        }
        .menuBarExtraStyle(.window)

        Window("Earshot", id: "main") {
            MainWindow().environment(model)
        }
        .defaultSize(width: 920, height: 640)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView().environment(model)
        }
    }

    private var menuBarSymbol: String {
        switch model.engine {
        case .listening: model.captureProblems.isEmpty ? "ear.badge.waveform" : "ear.trianglebadge.exclamationmark"
        case .failed: "ear.trianglebadge.exclamationmark"
        default: "ear"
        }
    }
}
