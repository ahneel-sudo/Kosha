import AppKit
import SwiftUI

struct AboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "Version \(short)" : "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: Space.md) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Kosha")
                .font(.largeTitle.weight(.semibold))
            Text("कोश · a treasury for your files")
                .foregroundStyle(.secondary)
            Text(version)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Backs up your Mac folders to OneDrive.")
                .padding(.top, Space.xs)
            Divider()
                .padding(.vertical, Space.xs)
            Text("Created by arcmac.app")
                .font(.callout.weight(.medium))
            Link("support@arcmac.app", destination: URL(string: "mailto:support@arcmac.app")!)
                .font(.callout)
        }
        .padding(Space.section)
        .frame(width: 340)
        .noInitialFocus()
    }
}
