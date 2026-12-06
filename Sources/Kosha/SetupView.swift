import AppKit
import KoshaKit
import SwiftUI

/// First launch: explain what Kosha does, then folders, schedule, destination,
/// and the first copy. Opens by itself until setup is finished.
struct SetupView: View {
    @EnvironmentObject private var controller: BackupController
    @Environment(\.dismissWindow) private var dismissWindow
    @ViewState private var step = 0
    @ViewState private var startedAt: Date? = nil

    private let titles = ["Choose folders to back up", "Choose a schedule", "Check where the backup goes"]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Space.md) {
                KoshaWordmark(size: 26)
                if step < 3 {
                    StepDots(current: step, count: 3)
                    Text("\(step + 1) of 3")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, Space.xxl)
            .padding(.bottom, Space.lg)

            // Each step scrolls, so a long account list or a warning never pushes
            // the buttons off the bottom of the fixed-size window.
            ScrollView {
                Group {
                    switch step {
                    case 0: folders
                    case 1: schedule
                    case 2: destination
                    default: firstCopy
                    }
                }
                .padding(.horizontal, Space.section)
                .padding(.bottom, Space.lg)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if step < 3 { navigation }
        }
        .frame(width: 560, height: 640)
        .background(KoshaColor.surface)
        .onAppear {
            controller.measureFolders()
            // While setup is open Kosha shows in the Dock, like the dashboard.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
        .onDisappear { MacSystem.updateDockIcon() }
    }

    // MARK: Step 1: folders

    private var folders: some View {
        VStack(spacing: Space.lg) {
            heading(titles[0], "Kosha will keep these folders safely backed up to OneDrive on this Mac.")
            VStack(spacing: 0) {
                ForEach(Array(controller.plan.sources.enumerated()), id: \.element.id) { index, source in
                    HStack(spacing: Space.md) {
                        Toggle(isOn: enabledBinding(source.id)) {
                            HStack(spacing: Space.md) {
                                FolderIcon(path: source.path, size: 32)
                                VStack(alignment: .leading, spacing: 2) { // grid: ok
                                    Text(source.displayName).fontWeight(.medium)
                                    Text(sizeLine(source))
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    if source.displayName == "Pictures" && photosLibrarySkipped {
                                        Text("The Photos library is left out. iCloud Photos or Time Machine backs it up safely.")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        Spacer(minLength: 0)
                        if !BackupPlan.defaultFolderNames.contains(where: { source.path == homePath($0) }) {
                            Button {
                                controller.remove(source)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove \(source.displayName) from the list")
                            .accessibilityLabel("Remove \(source.displayName)")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.md)
                    if index < controller.plan.sources.count - 1 { Divider() }
                }
            }
            .background(KoshaColor.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(KoshaColor.line))
            Button {
                controller.chooseFoldersToAdd()
                controller.measureFolders()
            } label: {
                Label("Add Another Folder…", systemImage: "plus")
            }
            Text("macOS may ask to let Kosha see Desktop, Documents, Pictures and Downloads. Click OK so they can be backed up.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var photosLibrarySkipped: Bool {
        controller.plan.excludes.contains { $0.lowercased() == "*.photoslibrary" }
    }

    private func homePath(_ name: String) -> String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name, isDirectory: true).path
    }

    private func sizeLine(_ source: SourceFolder) -> String {
        let short = source.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        if let bytes = controller.folderSizes[source.path] { return "\(short) · \(Format.bytes(bytes))" }
        if controller.sizingFolders.contains(source.path) { return "\(short) · counting…" }
        return short
    }

    // MARK: Step 2: schedule

    private var schedule: some View {
        VStack(spacing: Space.lg) {
            heading(titles[1], "Kosha checks for changes and copies them to your OneDrive folder.")
            VStack(spacing: Space.sm) {
                choice(.daily, "Every day", "Suggested. A quiet copy once a day.")
                choice(.hourly, "Every hour", "For work that changes all day.")
                choice(.weekly, "Every week", "For folders that rarely change.")
            }
            if controller.plan.schedule.kind.hasTime {
                HStack(spacing: Space.md) {
                    if controller.plan.schedule.kind == .weekly {
                        Picker("Day", selection: weekdayBinding) {
                            ForEach(1...7, id: \.self) { day in
                                Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Text("at")
                    DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Text("local time").foregroundStyle(.secondary)
                }
            }
            Toggle("Run when I'm on battery", isOn: batteryBinding)
            PrivacyNote()
        }
    }

    private func choice(_ kind: Schedule.Kind, _ title: String, _ detail: String) -> some View {
        let c = controller
        return ScheduleChoiceRow(title: title, detail: detail,
                                 selected: controller.plan.schedule.kind == kind) {
            c.plan.schedule.kind = kind
        }
    }

    // MARK: Step 3: destination

    private var destination: some View {
        VStack(spacing: Space.lg) {
            heading(titles[2], "Kosha copies your files into the OneDrive folder on this Mac. The OneDrive app then uploads them.")
            KoshaCard {
                HStack(spacing: Space.md) {
                    Image(systemName: "icloud.fill")
                        .font(.title)
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) { // grid: ok
                        if let root = controller.plan.oneDriveRoot {
                            let account = controller.accounts.first { $0.url.path == root }
                            Text(account?.title ?? URL(fileURLWithPath: root).lastPathComponent).fontWeight(.medium)
                            Text(controller.plan.backupRoot.map(shortPath) ?? "")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        } else {
                            Text("No OneDrive folder found").fontWeight(.medium)
                            Text("Install the OneDrive app and sign in with your work account, then choose its folder.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Choose…") { controller.chooseOneDriveFolder() }
                }
                if controller.accounts.count > 1 {
                    Picker("OneDrive account", selection: accountBinding) {
                        ForEach(controller.accounts) { Text($0.title).tag($0.url.path) }
                    }
                }
                Divider()
                LabeledContent("Folder name in OneDrive") {
                    TextField("Mac Backup", text: folderNameBinding)
                        .frame(maxWidth: 260)
                }
                Toggle("Add today's date and time to the name", isOn: datedBinding)
                Text(BackupPlan.hasDate(controller.plan.backupFolderName)
                     ? "The date marks when this backup began. Later backups keep updating this same folder."
                     : "Kosha creates this folder in OneDrive, with a folder for this Mac inside it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: Space.md) {
                flowStep("folder", "Kosha copies", "changed files on this Mac")
                Image(systemName: "arrow.right").foregroundStyle(.tertiary).padding(.top, Space.sm)
                flowStep("folder.badge.gearshape", "OneDrive folder", "on this Mac")
                Image(systemName: "arrow.right").foregroundStyle(.tertiary).padding(.top, Space.sm)
                flowStep("icloud.and.arrow.up", "OneDrive uploads", "to your work account")
            }
            if !controller.oneDriveRunning && controller.plan.oneDriveRoot != nil {
                Label("The OneDrive app isn't running. Kosha will still copy, and OneDrive uploads when it opens.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(KoshaColor.amber)
            }
            PrivacyNote()
        }
    }

    private func flowStep(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: Space.xs) {
            Image(systemName: symbol).font(.title2).foregroundStyle(KoshaColor.green)
            Text(title).font(.callout.weight(.medium))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    // MARK: Step 4: first copy

    private var firstCopy: some View {
        let finished = !controller.isRunning && startedAt != nil
            && (controller.lastReport.map { $0.started >= (startedAt ?? .distantFuture).addingTimeInterval(-2) } ?? false)
        return VStack(spacing: Space.lg) {
            if finished, let report = controller.lastReport {
                done(report)
            } else {
                ZStack {
                    ProgressRing(fraction: controller.progress.fraction, lineWidth: 10) // grid: ok (drawing)
                    if let f = controller.progress.fraction {
                        Text("\(Int((f * 100).rounded()))%")
                            .font(.title2.weight(.semibold))
                            .monospacedDigit()
                    }
                }
                .frame(width: 120, height: 120)
                .padding(.top, Space.lg)
                Text(controller.progress.phase == .scanning ? "Looking for files" : "Copying files")
                    .font(.title2.weight(.semibold))
                Text("\(controller.progress.filesCopied.formatted()) files copied")
                    .foregroundStyle(.secondary)
                Label("Destination: OneDrive on this Mac", systemImage: "icloud")
                    .foregroundStyle(.secondary)
                Text("You can close this window. Kosha keeps going in the menu bar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Close") { dismissWindow(id: "setup") }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func done(_ report: RunReport) -> some View {
        let ok = report.outcome == .success || report.outcome == .partial
        OverallMark(state: ok ? .upToDate : .attention, size: 88)
            .padding(.top, Space.lg)
        Text(ok ? "Your folders are backed up" : "Kosha couldn't finish the first copy")
            .font(.title2.weight(.semibold))
        Text(ok ? "Copied \(report.copied.formatted()) files. OneDrive will upload these files."
                : (report.message ?? "Open Kosha to see what went wrong, then try again."))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        if report.outcome == .partial {
            Text("A few files need attention. Open the dashboard to see which.")
                .font(.callout)
                .foregroundStyle(KoshaColor.amber)
        }
        if let next = controller.nextBackupText {
            Label("Next backup: \(next)", systemImage: "calendar")
                .foregroundStyle(.secondary)
        }
        HStack {
            if !ok { Button("Try Again") { controller.start() } }
            Button("Done") { dismissWindow(id: "setup") }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Bits

    private var navigation: some View {
        HStack {
            if step > 0 {
                Button("Back") { step -= 1 }
                    .controlSize(.large)
            }
            Spacer()
            if step < 2 {
                Button("Continue") { step += 1 }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(step == 0 && !controller.plan.sources.contains(where: \.enabled))
            } else {
                Button("Start Backup") {
                    startedAt = Date()
                    step = 3
                    controller.finishSetup(startBackup: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(controller.plan.oneDriveRoot == nil)
            }
        }
        .padding(Space.xxl)
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(spacing: Space.sm) {
            Text(title)
                .font(.title.weight(.bold))
            Text(detail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shortPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
    }

    /// Typing can't add characters OneDrive refuses; they become "-".
    private var folderNameBinding: Binding<String> {
        let c = controller
        return Binding {
            c.plan.backupFolderName
        } set: { value in
            c.plan.backupFolderName = String(value.map { OneDriveRules.invalidCharacters.contains($0) ? "-" : $0 })
        }
    }

    private var datedBinding: Binding<Bool> {
        let c = controller
        return Binding {
            BackupPlan.hasDate(c.plan.backupFolderName)
        } set: { on in
            let base = BackupPlan.removingDate(c.plan.backupFolderName)
            c.plan.backupFolderName = on ? BackupPlan.datedName(base) : (base.isEmpty ? "Mac Backup" : base)
        }
    }

    private func enabledBinding(_ id: UUID) -> Binding<Bool> {
        let c = controller
        return Binding {
            c.plan.sources.first { $0.id == id }?.enabled ?? false
        } set: { on in
            if let i = c.plan.sources.firstIndex(where: { $0.id == id }) { c.plan.sources[i].enabled = on }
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
}

/// The 1 — 2 — 3 step markers at the top of setup.
struct StepDots: View {
    let current: Int
    let count: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                ZStack {
                    Circle()
                        .fill(i <= current ? KoshaColor.green : KoshaColor.card)
                    Circle()
                        .strokeBorder(i <= current ? KoshaColor.green : KoshaColor.line, lineWidth: 1.5) // grid: ok (drawing)
                    Text("\(i + 1)")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(i <= current ? Color.white : Color.secondary)
                }
                .frame(width: 28, height: 28)
                if i < count - 1 {
                    Rectangle()
                        .fill(i < current ? KoshaColor.green : KoshaColor.line)
                        .frame(width: 64, height: 2)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

/// One schedule option in setup: a card that works like a radio button. It takes
/// keyboard focus (with the system focus ring), Space or Return picks it, and the
/// border darkens under the pointer.
struct ScheduleChoiceRow: View {
    let title: String
    let detail: String
    let selected: Bool
    let pick: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) { // grid: ok
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(Space.md)
        .contentShape(Rectangle())
        .background(KoshaColor.card, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
            .strokeBorder(selected ? Color.accentColor : (hovering ? Color.secondary : KoshaColor.line),
                          lineWidth: selected ? 2 : 1))
        .onTapGesture(perform: pick)
        .onHover { hovering = $0 }
        .focusable()
        .onKeyPress(.space) { pick(); return .handled }
        .onKeyPress(.return) { pick(); return .handled }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, pick)
    }
}
