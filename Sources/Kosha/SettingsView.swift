import AppKit
import KoshaKit
import SwiftUI

/// The Settings window: General, Folders, Schedule, About, in a sidebar.
struct SettingsView: View {
    @EnvironmentObject private var controller: BackupController

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                if controller.settingsTab == .general {
                    // A grouped Form scrolls by itself; inside a ScrollView it would collapse.
                    GeneralPane()
                } else {
                    ScrollView {
                        Group {
                            switch controller.settingsTab {
                            case .folders: FoldersPane()
                            case .schedule: SchedulePane()
                            default: AboutPane()
                            }
                        }
                        .padding(Space.section)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(KoshaColor.surface)
        }
        .frame(width: 820, height: 600)
        .noInitialFocus()
        .onDisappear { MacSystem.updateDockIcon() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(SettingsTab.allCases) { tab in
                let selected = controller.settingsTab == tab
                Button {
                    controller.settingsTab = tab
                } label: {
                    Label(tab.title, systemImage: tab.symbol)
                        .font(.title3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.sm)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? KoshaColor.green : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
        }
        .padding(Space.md)
        .padding(.top, Space.lg)
        .frame(width: 220)
        .background(.regularMaterial)
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, folders, schedule, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .folders: "Folders"
        case .schedule: "Schedule"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .folders: "folder"
        case .schedule: "calendar"
        case .about: "info.circle"
        }
    }
}

/// A page heading in the warm Settings style: big title, one plain sentence.
struct PaneHeader: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(title).font(.largeTitle.weight(.bold))
            Text(detail).font(.title3).foregroundStyle(.secondary)
            Divider().padding(.top, Space.sm)
        }
        .padding(.bottom, Space.sm)
    }
}

// MARK: General

struct GeneralPane: View {
    @EnvironmentObject private var controller: BackupController
    @ViewState private var opensAtLogin = MacSystem.opensAtLogin

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(title: "General", detail: "How Kosha starts and what it leaves out.")
                .padding([.horizontal, .top], Space.section)
            Form {
                Section("Startup") {
                    Toggle("Open Kosha when I log in", isOn: loginBinding)
                    Text("Kosha lives in the menu bar. Scheduled backups run while it's open.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                BackupRulesSettings()
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    private var loginBinding: Binding<Bool> {
        let state = $opensAtLogin
        return Binding {
            state.wrappedValue
        } set: { on in
            if let error = MacSystem.setOpensAtLogin(on) {
                BackupController.shared.notice = error
            }
            state.wrappedValue = MacSystem.opensAtLogin
        }
    }
}

// MARK: Folders

struct FoldersPane: View {
    @EnvironmentObject private var controller: BackupController

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            PaneHeader(title: "Folders", detail: "The folders Kosha keeps backed up. Each one lands in its own folder in OneDrive.")
            KoshaCard {
                if controller.plan.sources.isEmpty {
                    Text("No folders yet.").foregroundStyle(.secondary)
                }
                ForEach(controller.plan.sources) { source in
                    FolderRow(source: source, note: note(for: source), isOn: binding(for: source),
                              remove: { controller.remove(source) })
                    if source.id != controller.plan.sources.last?.id { Divider() }
                }
            }
            HStack {
                Button {
                    controller.chooseFoldersToAdd()
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                }
                if missingDefaults {
                    Button("Add Desktop, Documents, Pictures, Movies, Music, Downloads") { controller.restoreDefaultFolders() }
                }
            }
            Text("Everything inside each folder is backed up, except what General › Leave out lists. Switching a folder off keeps its copy in OneDrive.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var missingDefaults: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let have = Set(controller.plan.sources.map(\.path))
        return BackupPlan.defaultFolderNames.contains { !have.contains(home.appendingPathComponent($0).path) }
    }

    private func note(for source: SourceFolder) -> String? {
        controller.lastReport?.sources.first { $0.path == source.path }?.note
    }

    private func binding(for source: SourceFolder) -> Binding<Bool> {
        let c = controller
        let id = source.id
        return Binding {
            c.plan.sources.first { $0.id == id }?.enabled ?? false
        } set: { on in
            if let i = c.plan.sources.firstIndex(where: { $0.id == id }) { c.plan.sources[i].enabled = on }
        }
    }
}

// MARK: Schedule

struct SchedulePane: View {
    @EnvironmentObject private var controller: BackupController

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            PaneHeader(title: "Schedule backups", detail: "Kosha checks for changes and copies them to your OneDrive folder.")

            KoshaCard {
                HStack(spacing: Space.lg) {
                    Text("Run backups").font(.headline)
                    Picker("Run backups", selection: kindBinding) {
                        ForEach(Schedule.Kind.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    if controller.plan.schedule.kind == .weekly {
                        Picker("Day", selection: weekdayBinding) {
                            ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if controller.plan.schedule.kind.hasTime {
                        DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .datePickerStyle(.stepperField)
                        Text("Local time").foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                Toggle("Run when I'm on battery", isOn: batteryBinding)
                    .toggleStyle(.checkbox)
                if let next = controller.nextBackupText {
                    Label("Next backup: \(next)", systemImage: "calendar")
                        .foregroundStyle(.secondary)
                }
                if controller.plan.isPaused() {
                    HStack {
                        Label("Scheduled backups are paused.", systemImage: "pause.circle")
                            .foregroundStyle(KoshaColor.amber)
                        Button("Resume") { controller.resume() }
                    }
                }
            }

            Text("Backup location").font(.title2.weight(.semibold)).padding(.top, Space.sm)
            KoshaCard {
                HStack(spacing: Space.md) {
                    Image(systemName: "icloud.fill")
                        .font(.title)
                        .foregroundStyle(.blue)
                    Text(controller.plan.backupRoot.map(shortPath) ?? "No OneDrive folder chosen")
                        .font(.title3)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose…") { controller.chooseOneDriveFolder() }
                }
                if controller.accounts.count > 1 {
                    Picker("OneDrive account", selection: accountBinding) {
                        ForEach(controller.accounts) { Text($0.title).tag($0.url.path) }
                    }
                }
                Divider()
                LabeledContent("Backup folder in OneDrive") {
                    TextField("Mac Backup", text: nameBinding(\.backupFolderName))
                        .onSubmit { tidyNames() }
                        .frame(maxWidth: 240)
                }
                LabeledContent("This Mac's folder") {
                    TextField("My Mac", text: nameBinding(\.computerName))
                        .onSubmit { tidyNames() }
                        .frame(maxWidth: 240)
                }
                Text("Renaming either folder starts a fresh copy under the new name; the old one stays in OneDrive until you delete it there.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()
            Label("The OneDrive app uploads copied files. Kosha never asks for your Microsoft password.", systemImage: "info.circle")
                .foregroundStyle(.secondary)
        }
        .onAppear { controller.refreshEnvironment() }
        .onDisappear { tidyNames() }
    }

    private func shortPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
    }

    private var kindBinding: Binding<Schedule.Kind> {
        let c = controller
        return Binding { c.plan.schedule.kind } set: { c.plan.schedule.kind = $0 }
    }

    private var weekdayBinding: Binding<Int> {
        let c = controller
        return Binding { c.plan.schedule.weekday } set: { c.plan.schedule.weekday = $0 }
    }

    private var timeBinding: Binding<Date> {
        let c = controller
        return Binding {
            Calendar.current.date(bySettingHour: c.plan.schedule.hour, minute: c.plan.schedule.minute, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            c.plan.schedule.hour = parts.hour ?? 18
            c.plan.schedule.minute = parts.minute ?? 0
        }
    }

    private var batteryBinding: Binding<Bool> {
        let c = controller
        return Binding { !c.plan.onlyOnPowerAdapter } set: { c.plan.onlyOnPowerAdapter = !$0 }
    }

    private var accountBinding: Binding<String> {
        let c = controller
        return Binding { c.plan.oneDriveRoot ?? "" } set: { c.chooseOneDrive($0) }
    }

    /// Characters OneDrive refuses become "-" as you type; empty falls back on Return.
    private func nameBinding(_ key: WritableKeyPath<BackupPlan, String>) -> Binding<String> {
        let c = controller
        return Binding {
            c.plan[keyPath: key]
        } set: { value in
            c.plan[keyPath: key] = String(value.map { OneDriveRules.invalidCharacters.contains($0) ? "-" : $0 })
        }
    }

    private func tidyNames() {
        let p = controller.plan
        if p.backupFolderName != p.effectiveBackupFolderName { controller.plan.backupFolderName = p.effectiveBackupFolderName }
        if p.computerName != p.effectiveComputerName { controller.plan.computerName = p.effectiveComputerName }
    }
}

// MARK: About

struct AboutPane: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            PaneHeader(title: "About", detail: "A quiet companion that keeps your folders copied to OneDrive.")
            AboutView()
                .frame(maxWidth: .infinity)
        }
    }
}

/// General › Deleted files, Leave out, Disk space.
struct BackupRulesSettings: View {
    @EnvironmentObject private var controller: BackupController

    var body: some View {
        Section("Deleted files") {
            Picker("When I delete a file on this Mac", selection: $controller.plan.deletionPolicy) {
                Text("Keep it in the backup").tag(DeletionPolicy.keep)
                Text("Remove it from the backup too").tag(DeletionPolicy.mirror)
            }
            .pickerStyle(.radioGroup)
            Text(controller.plan.deletionPolicy == .keep
                 ? "Safest. The backup only grows, so a file deleted by mistake can still be restored."
                 : "The backup matches your Mac. Removed files go to the OneDrive recycle bin, where your organisation's retention rules apply. Kosha skips removal when a folder could not be read fully or more than half of it would go.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        Section {
            Toggle("Skip hidden files (names starting with a dot)", isOn: $controller.plan.skipHiddenFiles)
            TextEditor(text: excludesText)
                .font(.body.monospaced())
                .frame(height: 120)
            HStack {
                Text("One pattern per line. * matches anything: *.tmp, node_modules, .DS_Store")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset") { controller.plan.excludes = BackupPlan.defaultExcludes }
                    .controlSize(.small)
            }
        } header: {
            Text("Leave out")
        }
        Section {
            Toggle("Free up space once OneDrive has uploaded a file", isOn: $controller.plan.freeUpSpaceAfterUpload)
            HStack {
                Text("Uploaded backup files become online-only, like Free Up Space in Finder. On the same disk the backup copies are clones and use little space anyway.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(controller.isFreeingSpace ? "Freeing…" : "Free Up Space Now") { controller.freeUpSpace() }
                    .controlSize(.small)
                    .disabled(controller.isRunning || controller.isFreeingSpace)
            }
        } header: {
            Text("Disk space")
        }
    }

    private var excludesText: Binding<String> {
        let c = controller
        return Binding {
            c.plan.excludes.map { $0 == "Icon\r" ? "Icon\\r" : $0 }.joined(separator: "\n")
        } set: { text in
            c.plan.excludes = text.components(separatedBy: "\n").map { $0 == "Icon\\r" ? "Icon\r" : $0 }
        }
    }
}
