import SwiftUI
import Carbon.HIToolbox

@main
struct F2RemoteApp: App {
    @StateObject private var model: AppModel
    private let hotKeys = HotKeys()

    init() {
        Theme.registerFonts()
        let m = AppModel()
        _model = StateObject(wrappedValue: m)
        MainActor.assumeIsolated { Snapshot.runIfRequested(m) }
        hotKeys.register(kVK_ANSI_R) { m.toggleRec() }
        hotKeys.register(kVK_ANSI_M) { m.mark() }
        hotKeys.register(kVK_ANSI_T) { m.syncClock() }
    }

    var body: some Scene {
        Window("F2 Remote", id: "main") {
            MainView().environmentObject(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands { AppCommands(model: model) }

        Window("Settings", id: "settings") {
            SettingsView().environmentObject(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        Window("SD Card Import", id: "import") {
            ImportView().environmentObject(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1180, height: 620)

        MenuBarExtra {
            MenuBarPanel().environmentObject(model)
        } label: {
            MenuBarLabel().environmentObject(model)
        }
        .menuBarExtraStyle(.window)
    }
}

struct AppCommands: Commands {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openWindow(id: "settings") }.keyboardShortcut(",")
        }
        CommandMenu("Recorder") {
            Button(model.recording ? "Stop" : "Record") { model.toggleRec() }
            Button("Drop Mark") { model.mark() }
            Button("Sync F2 Clock") { model.syncClock() }
            Divider()
            Button("Import SD Card") { openWindow(id: "import") }.keyboardShortcut("i")
        }
    }
}
