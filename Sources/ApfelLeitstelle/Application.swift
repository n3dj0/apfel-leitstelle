import SwiftUI

#if !arch(arm64)
#error("Apfel Leitstelle requires Apple Silicon.")
#endif

extension Notification.Name {
    static let addService = Notification.Name("ApfelLeitstelle.addService")
    static let refreshDashboard = Notification.Name("ApfelLeitstelle.refresh")
}

@main
struct LeitstelleApplication: App {
    @StateObject private var monitor = Monitor()

    var body: some Scene {
        Window("Apfel Leitstelle", id: "dashboard") {
            Dashboard().environmentObject(monitor).tint(.leaf)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 710)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Service…") { NotificationCenter.default.post(name: .addService, object: nil) }
                    .keyboardShortcut("n")
                Button("Refresh Now") { NotificationCenter.default.post(name: .refreshDashboard, object: nil) }
                    .keyboardShortcut("r")
            }
        }
    }
}
