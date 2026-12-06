import AppKit
import KoshaKit
import SwiftUI

// Kosha: backs up Desktop, Documents, Pictures, Movies, Music, and Downloads (or any
// folders you pick) into your OneDrive folder. The OneDrive app uploads them.
//   Kosha                       the app (menu bar icon plus a window)
//   KOSHA_HOME=<dir> Kosha      keep settings, history, and logs in <dir> (tests)
//   Kosha --selftest            run the self-test in /tmp and quit with 0 or 1 (tools/selftest.sh)
//   APP_ACCENT=<id> Kosha       run with another accent from Theme.all (UI/Theme.swift)

@main
struct KoshaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var controller = BackupController.shared

    var body: some Scene {
        Window("Kosha", id: "main") {
            MainView()
                .environmentObject(controller)
                .themed()
                .frame(minWidth: 780, minHeight: 540)
        }
        .defaultSize(width: 960, height: 680)
        // Kosha starts quietly in the menu bar; the dashboard opens from the popover.
        .defaultLaunchBehavior(.suppressed)
        .commands { KoshaCommands(controller: controller) }

        // First launch: a short setup that explains Kosha, then folders, schedule, destination.
        Window("Welcome to Kosha", id: "setup") {
            SetupView()
                .environmentObject(controller)
                .themed()
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(controller.needsSetup ? .presented : .suppressed)

        Window("About Kosha", id: "about") {
            AboutView()
                .themed()
                .onDisappear { MacSystem.updateDockIcon() }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView()
                .environmentObject(controller)
                .themed()
        }
        .windowResizability(.contentSize)

        // The quiet companion: a popover under the menu-bar icon.
        MenuBarExtra {
            PopoverView()
                .environmentObject(controller)
                .themed()
        } label: {
            MenuBarIcon(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }
}

struct KoshaCommands: Commands {
    @ObservedObject var controller: BackupController
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Kosha") {
                openWindow(id: "about")
                NSApp.activate()
            }
        }
        CommandGroup(replacing: .newItem) {}
        CommandMenu("Backup") {
            Button("Back Up Now") { controller.start() }
                .keyboardShortcut("b")
                .disabled(controller.isRunning)
            Button("Stop Backup") { controller.stop() }
                .keyboardShortcut(".")
                .disabled(!controller.isRunning)
            Divider()
            Button("Show Backup in Finder") { controller.showBackupInFinder() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(controller.plan.backupRoot == nil)
            Button("Restore Files…") { controller.chooseFilesToRestore() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(controller.plan.backupRoot == nil || controller.isRestoring)
            Button("Free Up Space Now") { controller.freeUpSpace() }
                .disabled(controller.isRunning || controller.isFreeingSpace)
            Divider()
            if controller.plan.isPaused() {
                Button("Resume Scheduled Backups") { controller.resume() }
            } else {
                Menu("Pause Scheduled Backups") {
                    Button("For 1 Hour") { controller.pause(.hour) }
                    Button("Until Tomorrow") { controller.pause(.untilTomorrow) }
                    Button("Until I Resume") { controller.pause(.untilResumed) }
                }
            }
            Divider()
            Button("Add Folder…") {
                controller.settingsTab = .folders
                controller.chooseFoldersToAdd()
            }
            .keyboardShortcut("n")
            Button("Set Up Kosha Again…") { openWindow(id: "setup"); NSApp.activate() }
        }
        CommandGroup(after: .sidebar) {
            ForEach(Array(Page.allCases.enumerated()), id: \.element) { index, page in
                Button(page.title) { controller.page = page }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--selftest") {
            exit(SelfTest.run())
        }
        // A menu bar app: no Dock icon until the main window opens (MainView).
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        BackupController.shared.startScheduler()
        MacSystem.askForNotifications()
        if BackupController.shared.needsSetup { NSApp.activate() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard BackupController.shared.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "A backup is running"
        alert.informativeText = "If you quit now, the backup stops at once. Files already copied stay in OneDrive and nothing is left half-written. The next backup picks up the rest."
        alert.addButton(withTitle: "Keep Backing Up")
        alert.addButton(withTitle: "Quit")
        if alert.runModal() == .alertSecondButtonReturn {
            BackupController.shared.stop()
            return .terminateNow
        }
        return .terminateCancel
    }
}
