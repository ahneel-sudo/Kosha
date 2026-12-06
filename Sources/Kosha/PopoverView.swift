import AppKit
import KoshaKit
import SwiftUI

/// The menu-bar popover: how things stand, each folder, the next backup,
/// Back Up Now, and Settings / Pause. Everyday use starts and ends here.
struct PopoverView: View {
    @EnvironmentObject private var controller: BackupController
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if controller.needsSetup {
                setupPrompt
            } else {
                hero
                Divider().padding(.horizontal, Space.lg)
                folderList
                Divider().padding(.horizontal, Space.lg)
                nextBackup
                actionButton
                Divider()
                footer
            }
        }
        .frame(width: 340)
        .background(KoshaColor.surface)
    }

    // MARK: Parts

    private var header: some View {
        HStack {
            KoshaWordmark(size: 18)
            Spacer()
            Menu {
                Button("Open Kosha…") { open("main") }
                Button("History") {
                    controller.page = .history
                    open("main")
                }
                Divider()
                Button("Restore Files…") { controller.chooseFilesToRestore() }
                    .disabled(controller.plan.backupRoot == nil || controller.isRestoring)
                Button("Show Backup in Finder") { controller.showBackupInFinder() }
                    .disabled(controller.plan.backupRoot == nil)
                Divider()
                Button("About Kosha") { open("about") }
                Button("Quit Kosha") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 28, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
    }

    private var hero: some View {
        let status = controller.overallStatus
        return HStack(spacing: Space.md) {
            OverallMark(state: status.state, fraction: controller.isRunning ? controller.progress.fraction : nil)
            VStack(alignment: .leading, spacing: 2) { // grid: ok
                Text(status.title)
                    .font(.headline)
                Text(status.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.lg)
    }

    private var folderList: some View {
        VStack(spacing: 0) {
            let folders = controller.folderStatuses
            if folders.isEmpty {
                Text("No folders chosen yet.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, Space.md)
            }
            ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                HStack(spacing: Space.md) {
                    FolderIcon(path: folder.path, size: 22)
                    Text(folder.name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Spacer()
                    StatusBadge(state: folder.state, label: folder.label)
                }
                .padding(.vertical, Space.sm)
                .help(folder.detail ?? "")
                if index < folders.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.xs)
    }

    private var nextBackup: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "calendar")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) { // grid: ok
                Text("Next scheduled backup:")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(controller.nextBackupText ?? "None. Backs up when you click Back Up Now.")
                    .font(.callout.weight(.semibold))
            }
            Spacer()
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
    }

    private var actionButton: some View {
        Group {
            if controller.isRunning {
                Button {
                    controller.stop()
                } label: {
                    Text("Stop Backup").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            } else {
                Button {
                    controller.start()
                } label: {
                    Text("Back Up Now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!controller.hasWork)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.md)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            // A menu-bar app has to come forward itself, or Settings opens behind other apps.
            Button {
                NSApp.activate()
                openSettings()
            } label: {
                Label("Settings", systemImage: "gearshape")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderless)
            Divider().frame(height: 16)
            Group {
                if controller.plan.isPaused() {
                    Button {
                        controller.resume()
                    } label: {
                        Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderless)
                } else {
                    Menu {
                        Button("Pause for 1 Hour") { controller.pause(.hour) }
                        Button("Pause Until Tomorrow") { controller.pause(.untilTomorrow) }
                        Button("Pause Until I Resume") { controller.pause(.untilResumed) }
                    } label: {
                        Label("Pause", systemImage: "pause")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .foregroundStyle(.primary)
        .padding(.vertical, Space.sm)
    }

    private var setupPrompt: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Let's set up your backup")
                .font(.headline)
            Text("Choose your folders and a schedule. It takes about a minute.")
                .foregroundStyle(.secondary)
            Button {
                open("setup")
            } label: {
                Text("Set Up Kosha").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(Space.lg)
    }

    private func open(_ id: String) {
        openWindow(id: id)
        NSApp.activate()
    }
}
