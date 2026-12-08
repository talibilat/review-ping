import AppKit
import SwiftUI

@main
struct ReviewPingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var state = ReviewPingState.shared

    // Everything, settings included, lives in the menu bar dropdown.
    var body: some Scene {
        MenuBarExtra {
            PopoverView(state: state)
        } label: {
            MenuBarLabel(state: state)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let atLogin = Self.launchedAsLoginItem()
        if !Demo.isOn { Task { @MainActor in
            var note = ""
            do { try LoginItem.sync() } catch { note = ", couldn't register: \(error.localizedDescription)" }
            PasteLog.write("started\(atLogin ? " at login" : ""), open at login: \(LoginItem.isOn ? "on" : LoginItem.needsApproval ? "needs approval" : "off")\(note)")
        } }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { Dropdown.keepOnScreen(window) }
        }
        // Opening the app yourself drops the menu down, so you can see it
        // started. Starting at login stays quiet in the menu bar.
        guard !Self.launchedAsLoginItem() else { return }
        Task { @MainActor in
            // Give the menu bar icon a moment to appear first.
            try? await Task.sleep(for: .milliseconds(800))
            Dropdown.open()
        }
    }

    /// Opening the app again while it's running, for example from Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in Dropdown.open() }
        return false
    }

    private static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication
        else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

/// Opens the menu bar dropdown as if its icon was clicked, and keeps it below the menu bar.
@MainActor
enum Dropdown {
    static func open() {
        // SwiftUI keeps the menu bar icon in a status bar window. Clicking
        // its button opens the dropdown. Do nothing if it's already open.
        guard !NSApp.windows.contains(where: { isDropdown($0) && $0.isVisible }) else { return }
        // With several screens there is one icon per menu bar. Use the one on
        // the screen the pointer is on.
        let icons = NSApp.windows.filter { String(describing: type(of: $0)).contains("NSStatusBarWindow") }
        let pointer = NSEvent.mouseLocation
        guard let icon = icons.first(where: { screen(of: $0)?.frame.contains(pointer) ?? false }) ?? icons.first,
              let button = (icon.value(forKey: "statusItem") as? NSStatusItem)?.button
        else { return }
        NSApp.activate(ignoringOtherApps: true)
        button.performClick(nil)
        // macOS places the dropdown under the first screen's icon, even when
        // that menu bar is hidden. Move it under the icon that was clicked.
        Task { @MainActor in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(30))
                if let dropdown = NSApp.windows.first(where: { isDropdown($0) && $0.frame.width > 0 }) {
                    place(dropdown, under: icon)
                    return
                }
            }
        }
    }

    /// Moves the dropdown down if its top is under or above the menu bar,
    /// for example when it opens under an auto-hidden menu bar.
    static func keepOnScreen(_ window: NSWindow) {
        guard isDropdown(window), window.frame.width > 0, let screen = screen(of: window) else { return }
        let top = menuBarBottom(on: screen)
        guard window.frame.maxY > top else { return }
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
    }

    private static func place(_ dropdown: NSWindow, under icon: NSWindow) {
        guard let screen = screen(of: icon) else { return }
        let width = dropdown.frame.width
        let x = min(max(icon.frame.midX - width / 2, screen.frame.minX + 8), screen.frame.maxX - width - 8)
        dropdown.setFrameTopLeftPoint(NSPoint(x: x, y: min(icon.frame.minY, menuBarBottom(on: screen))))
    }

    /// Just below where the menu bar sits, whether it's showing or hidden.
    private static func menuBarBottom(on screen: NSScreen) -> CGFloat {
        screen.frame.maxY - NSStatusBar.system.thickness - 6
    }

    /// The screen a window is on. A hidden menu bar sits above its screen,
    /// so fall back to the screen below it.
    private static func screen(of window: NSWindow) -> NSScreen? {
        window.screen ?? NSScreen.screens.first { screen in
            (screen.frame.minX..<screen.frame.maxX).contains(window.frame.midX) && window.frame.minY >= screen.frame.maxY - 1
        }
    }

    private static func isDropdown(_ window: NSWindow) -> Bool {
        String(describing: type(of: window)).contains("MenuBarExtraWindow")
    }
}

private struct MenuBarLabel: View {
    let state: ReviewPingState

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: state.problem == nil ? "arrow.triangle.pull" : "exclamationmark.triangle")
            if state.waitingCount > 0 {
                Text("\(state.waitingCount)")
                    .monospacedDigit()
            }
        }
        .accessibilityLabel(state.menuBarDescription)
        .task { state.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            state.checkNow()
        }
    }
}

