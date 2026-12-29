import AppKit
import SwiftUI

@main
struct DeckLinkProApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AgentModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.isOnline ? "square.grid.3x3.fill" : "square.grid.3x3")
                .accessibilityLabel(model.isOnline ? "DeckLink đang kết nối" : "DeckLink")
        }
        Window("DeckLink Pro", id: "main") {
            MainView(model: model)
        }
        .defaultSize(width: 860, height: 580)
        .commandsRemoved()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        _ = AgentModel.shared
        // Chỉ hiện trên Dock khi cửa sổ mở; bình thường app nằm ở thanh menu.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { n in
            guard (n.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true else { return }
            MainActor.assumeIsolated { _ = NSApp.setActivationPolicy(.accessory) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ n: Notification) { AgentModel.shared.server?.stop() }
}

private struct MenuContent: View {
    let model: AgentModel
    @Environment(\.openWindow) private var openWindow

    private func open() {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some View {
        if let s = model.server {
            let names = s.devices.devices.filter { s.online[$0.id] != nil }.map(\.name)
            Text(names.isEmpty ? "Chưa có iPhone kết nối" : "Đang kết nối: " + names.joined(separator: ", "))
        }
        if !model.accessibility { Button("⚠︎ Cấp quyền Accessibility…") { model.requestAccessibility(); open() } }
        Divider()
        Button("Mở DeckLink Pro…", action: open).keyboardShortcut("o")
        Button("Ghép thiết bị mới…") { model.beginPairing(); open() }
        Divider()
        Button("Thoát DeckLink Pro") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
