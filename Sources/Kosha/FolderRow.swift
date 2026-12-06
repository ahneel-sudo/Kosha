import AppKit
import KoshaKit
import SwiftUI

/// One folder in Settings › Folders: its Finder icon, name, path, an on/off switch, and remove.
struct FolderRow: View {
    let source: SourceFolder
    let note: String?
    @Binding var isOn: Bool
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Space.md) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: source.path))
                .resizable()
                .frame(width: 32, height: 32)
                .opacity(isOn ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 2) { // grid: ok
                Text(source.displayName)
                    .fontWeight(.medium)
                Text(source.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(KoshaColor.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if source.backupName != source.displayName {
                Text("as “\(source.backupName)”")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle("Back up \(source.displayName)", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
            Button(action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove \(source.displayName) from the backup list (the backup in OneDrive stays)")
            .accessibilityLabel("Remove \(source.displayName)")
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([source.url]) }
            Button("Remove from Backup List", role: .destructive, action: remove)
        }
    }
}
