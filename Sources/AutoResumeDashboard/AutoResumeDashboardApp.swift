import SwiftUI

@main
struct AutoResumeDashboardApp: App {
    @StateObject private var store = SessionStore()
    @StateObject private var enumerator = TerminalEnumerator()
    @StateObject private var logs = LogTail()

    var body: some Scene {
        Window("Auto-Resume Dashboard", id: "dashboard") {
            DashboardView()
                .environmentObject(store)
                .environmentObject(enumerator)
                .environmentObject(logs)
                .frame(minWidth: 720, minHeight: 460)
                .onAppear {
                    store.load()
                    enumerator.refresh()
                    logs.refresh()
                }
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 900, height: 560)
    }
}
