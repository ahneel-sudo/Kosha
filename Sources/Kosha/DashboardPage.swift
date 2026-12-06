import AppKit
import KoshaKit
import SwiftUI

/// The detail window: how things stand, the next run, Back Up Now, and one
/// card per folder. Makes one thing clear: Kosha copies into the OneDrive
/// folder; the OneDrive app uploads.
struct DashboardPage: View {
    @EnvironmentObject private var controller: BackupController
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                warnings
                summary
                copyFlow
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: Space.lg)], spacing: Space.lg) {
                    ForEach(controller.folderStatuses) { folder in
                        FolderCard(folder: folder)
                    }
                }
                if controller.plan.sources.isEmpty {
                    KoshaCard {
                        Text("No folders yet.").font(.headline)
                        Button("Choose Folders…") { openFolderSettings() }
                    }
                }
            }
            .padding(Space.margin)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(KoshaColor.surface)
    }

    // MARK: Summary

    private var summary: some View {
        let status = controller.overallStatus
        return KoshaCard {
            HStack(alignment: .center, spacing: Space.lg) {
                OverallMark(state: status.state, fraction: controller.isRunning ? controller.progress.fraction : nil, size: 56)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(status.title).font(.title2.weight(.semibold))
                    Text(status.detail).foregroundStyle(.secondary)
                    Label(controller.nextBackupText.map { "Next backup: \($0)" } ?? "No schedule: backs up when you click Back Up Now",
                          systemImage: "calendar")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: Space.sm) {
                    if controller.isRunning {
                        Button("Stop") { controller.stop() }
                            .controlSize(.large)
                    } else {
                        Button {
                            controller.start()
                        } label: {
                            Text("Back Up Now").padding(.horizontal, Space.sm)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!controller.hasWork)
                    }
                    if controller.plan.isPaused() {
                        Button("Resume Schedule") { controller.resume() }
                            .controlSize(.small)
                    }
                }
            }
            if controller.isRunning {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if let f = controller.progress.fraction {
                        ProgressView(value: f).tint(KoshaColor.green)
                    } else {
                        ProgressView().progressViewStyle(.linear).tint(KoshaColor.green)
                    }
                    if !controller.progress.currentItem.isEmpty {
                        Text("\(controller.progress.sourceName) › \(controller.progress.currentItem)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    /// Kosha copies → OneDrive folder on this Mac → OneDrive uploads.
    private var copyFlow: some View {
        HStack(spacing: Space.md) {
            flowPart("arrow.triangle.2.circlepath", "Kosha copies changed files", KoshaColor.green)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            flowPart("folder", controller.plan.oneDriveRoot.map { "Into " + URL(fileURLWithPath: $0).lastPathComponent } ?? "Into the OneDrive folder", KoshaColor.green)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            flowPart("icloud.and.arrow.up",
                     controller.oneDriveRunning ? "OneDrive uploads them" : "OneDrive uploads when it's running",
                     controller.oneDriveRunning ? Color.blue : KoshaColor.amber)
            Spacer()
            Button("Show in Finder") { controller.showBackupInFinder() }
                .controlSize(.small)
                .disabled(controller.plan.backupRoot == nil)
        }
        .font(.callout)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(KoshaColor.greenSoft.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
    }

    private func flowPart(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text)
        }
    }

    private func openFolderSettings() {
        controller.settingsTab = .folders
        openSettings()
    }

    // MARK: Warnings

    @ViewBuilder
    private var warnings: some View {
        if controller.plan.oneDriveRoot == nil {
            Warning(symbol: "icloud.slash",
                    title: "No OneDrive folder found",
                    text: "Install the OneDrive app and sign in with your work account. Kosha then finds the folder by itself, or you can choose it in Settings › Schedule.",
                    button: "Get OneDrive") { MacSystem.openOneDriveApp() }
        } else if !controller.oneDriveRunning {
            Warning(symbol: "exclamationmark.icloud",
                    title: "The OneDrive app isn't running",
                    text: "Kosha still copies into your OneDrive folder. The files upload once the OneDrive app is open.",
                    button: "Open OneDrive") {
                MacSystem.openOneDriveApp()
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    MainActor.assumeIsolated { BackupController.shared.refreshEnvironment() }
                }
            }
        }
        if let last = controller.lastReport, let other = last.otherOwner, !controller.isRunning {
            OwnerConflictWarning(otherMac: other)
        }
        if let last = controller.lastReport, last.sources.contains(where: { $0.unreadable && $0.note?.contains("Privacy") == true }) {
            Warning(symbol: "lock",
                    title: "macOS blocked some folders",
                    text: "Allow Kosha in System Settings › Privacy & Security › Files and Folders, then back up again.",
                    button: "Open Settings") { MacSystem.openFilesAndFoldersSettings() }
        }
    }
}

/// One folder: icon, name, status, last backup, files copied.
struct FolderCard: View {
    @EnvironmentObject private var controller: BackupController
    let folder: FolderStatus

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                FolderIcon(path: folder.path, size: 36)
                VStack(alignment: .leading, spacing: 2) { // grid: ok
                    Text(folder.name).font(.headline)
                    Text(folder.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            StatusBadge(state: folder.state, label: folder.label)
            if folder.state == .copying {
                if let f = controller.progress.fraction {
                    ProgressView(value: f).tint(KoshaColor.green)
                } else {
                    ProgressView().progressViewStyle(.linear).tint(KoshaColor.green)
                }
            }
            Divider()
            row("Last backup", folder.lastBackup.map { StatusBuilder.when($0) } ?? "Not yet")
            row("Last time", folder.state == .off ? "Not backed up (off)"
                : folder.filesCopied == 0 ? "No changed files" : "Copied \(folder.filesCopied.formatted()) changed file\(folder.filesCopied == 1 ? "" : "s")")
            if let detail = folder.detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(KoshaColor.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KoshaColor.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            .strokeBorder(folder.state == .needsAttention ? KoshaColor.amber.opacity(0.6) : KoshaColor.line, lineWidth: 1))
        .opacity(folder.state == .off ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }
}

struct OwnerConflictWarning: View {
    @EnvironmentObject private var controller: BackupController
    @Environment(\.openSettings) private var openSettings
    let otherMac: String

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "macbook.and.iphone")
                .font(.title2)
                .foregroundStyle(KoshaColor.amber)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Another Mac uses this backup folder").font(.headline)
                Text("“\(otherMac)” backs up to \(controller.plan.effectiveBackupFolderName) › \(controller.plan.effectiveComputerName). Two Macs in one folder would overwrite each other. Rename this Mac's folder, or take it over if it was this Mac before Kosha was reinstalled.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Rename This Mac's Folder…") {
                        controller.settingsTab = .schedule
                        openSettings()
                    }
                    Button("Take Over") { controller.takeOverBackupFolder() }
                }
                .padding(.top, Space.xs)
            }
            Spacer()
        }
        .padding(Space.lg)
        .background(KoshaColor.amberSoft, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// A highlighted problem with one button to fix it.
struct Warning: View {
    let symbol: String
    let title: String
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(KoshaColor.amber)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(.headline)
                Text(text)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(button, action: action)
        }
        .padding(Space.lg)
        .background(KoshaColor.amberSoft, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

extension String {
    /// "Today at 1 PM" → "today at 1 PM".
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
