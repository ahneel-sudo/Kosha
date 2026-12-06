import KoshaKit
import SwiftUI

/// Past runs on the left, the chosen run's details and problems on the right.
struct HistoryPage: View {
    @EnvironmentObject private var controller: BackupController
    @ViewState private var selection: UUID? = nil

    var body: some View {
        if controller.history.isEmpty {
            ContentUnavailableView("No backups yet",
                                   systemImage: "clock.arrow.circlepath",
                                   description: Text("Each backup shows up here with what was copied and anything that went wrong."))
        } else {
            HStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(controller.history) { run in
                        RunRow(run: run).tag(Optional(run.id))
                    }
                }
                .frame(width: 280)
                .contextMenu {
                    Button("Clear History") { controller.clearHistory() }
                }
                Divider()
                if let run = selectedRun {
                    RunDetail(run: run)
                } else {
                    ContentUnavailableView("Pick a backup", systemImage: "sidebar.left")
                }
            }
            .onAppear {
                if selection == nil { selection = controller.history.first?.id }
            }
        }
    }

    private var selectedRun: RunReport? {
        controller.history.first { $0.id == selection } ?? controller.history.first
    }
}

struct RunRow: View {
    let run: RunReport

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: OutcomeStyle.symbol(run.outcome))
                .foregroundStyle(OutcomeStyle.color(run.outcome))
            VStack(alignment: .leading, spacing: 2) { // grid: ok
                Text(Format.when(run.started))
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2) // grid: ok
    }

    private var summary: String {
        switch run.outcome {
        case .failed: return run.message ?? "Failed"
        case .cancelled: return "Stopped · \(run.copied.formatted()) copied"
        default:
            return run.copied == 0 ? "No changes" : "\(run.copied.formatted()) files · \(Format.bytes(run.bytesCopied))"
        }
    }
}

struct RunDetail: View {
    @EnvironmentObject private var controller: BackupController
    let run: RunReport

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack(alignment: .firstTextBaseline) {
                    Label(run.outcome.title, systemImage: OutcomeStyle.symbol(run.outcome))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(OutcomeStyle.color(run.outcome))
                    Spacer()
                    Button("Open Log") { controller.showLog(run) }
                }
                Text("\(run.started.formatted(date: .long, time: .shortened)) · took \(Format.duration(run.duration))")
                    .foregroundStyle(.secondary)
                if let message = run.message {
                    Text(message)
                }

                Card {
                    Grid(alignment: .leading, horizontalSpacing: Space.lg, verticalSpacing: Space.sm) {
                        GridRow {
                            Text("Folder").fontWeight(.medium)
                            Text("Copied").fontWeight(.medium)
                            Text("Unchanged").fontWeight(.medium)
                            Text("Skipped").fontWeight(.medium)
                            Text("Failed").fontWeight(.medium)
                            if run.deleted > 0 { Text("Removed").fontWeight(.medium) }
                        }
                        Divider()
                        ForEach(run.sources, id: \.path) { s in
                            GridRow {
                                VStack(alignment: .leading, spacing: 2) { // grid: ok
                                    Text(s.name)
                                    if let note = s.note {
                                        Text(note)
                                            .font(.caption)
                                            .foregroundStyle(s.unreadable || s.incomplete == true ? AnyShapeStyle(KoshaColor.amber) : AnyShapeStyle(.secondary))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Text(s.copied.formatted())
                                Text(s.unchanged.formatted())
                                Text(s.skipped.formatted())
                                Text(s.failed.formatted())
                                if run.deleted > 0 { Text(s.deleted.formatted()) }
                            }
                            .monospacedDigit()
                        }
                    }
                }

                if let removed = run.removed, !removed.isEmpty {
                    DisclosureGroup(removed.count < run.deleted
                                    ? "Removed from the backup (first \(removed.count) of \(run.deleted.formatted()))"
                                    : "Removed from the backup (\(removed.count))") {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(Array(removed.enumerated()), id: \.offset) { _, path in
                                Label(path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"),
                                      systemImage: "trash")
                                    .font(.callout)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(.top, Space.xs)
                    }
                    .font(.headline)
                }

                if !run.issues.isEmpty {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        Text(run.issueCount > run.issues.count
                             ? "Problems (first \(run.issues.count) of \(run.issueCount.formatted()); the log has the rest)"
                             : "Problems (\(run.issueCount))")
                            .font(.headline)
                        ForEach(Array(run.issues.enumerated()), id: \.offset) { _, issue in
                            IssueRow(issue: issue)
                        }
                    }
                }
            }
            .padding(Space.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct IssueRow: View {
    let issue: Issue

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: issue.kind == .failed ? "xmark.octagon" : "minus.circle")
                .foregroundStyle(issue.kind == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 2) { // grid: ok
                Text(issue.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(issue.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

enum OutcomeStyle {
    static func symbol(_ o: Outcome) -> String {
        switch o {
        case .success: "checkmark.circle.fill"
        case .partial: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        case .cancelled: "pause.circle.fill"
        }
    }

    static func color(_ o: Outcome) -> AnyShapeStyle {
        switch o {
        case .success: AnyShapeStyle(KoshaColor.green)
        case .partial: AnyShapeStyle(KoshaColor.amber)
        case .failed: AnyShapeStyle(.red)
        case .cancelled: AnyShapeStyle(.secondary)
        }
    }
}
