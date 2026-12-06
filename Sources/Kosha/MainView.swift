import AppKit
import KoshaKit
import SwiftUI

/// The main window: a sidebar with Dashboard and History.
struct MainView: View {
    @EnvironmentObject private var controller: BackupController

    var body: some View {
        let c = controller
        NavigationSplitView {
            List(selection: Binding(get: { c.page }, set: { if let p = $0 { c.page = p } })) {
                ForEach(Page.allCases) { page in
                    Label(page.title, systemImage: page.symbol)
                        .tag(page)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            VStack(spacing: 0) {
                if let notice = controller.notice {
                    NoticeBar(text: notice) { controller.notice = nil }
                }
                switch controller.page {
                case .dashboard: DashboardPage()
                case .history: HistoryPage().background(KoshaColor.surface)
                }
            }
            .navigationTitle(controller.page.title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        controller.chooseFilesToRestore()
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward.circle")
                    }
                    .help("Copy files back from the OneDrive backup")
                    .disabled(controller.plan.backupRoot == nil || controller.isRestoring)

                    Button {
                        controller.showBackupInFinder()
                    } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }
                    .help("Show the backup folder in Finder")
                    .disabled(controller.plan.backupRoot == nil)

                    if controller.isRunning {
                        Button {
                            controller.stop()
                        } label: {
                            Label("Stop", systemImage: "stop.circle")
                        }
                        .help("Stop the backup after the current file")
                    } else {
                        Button {
                            controller.start()
                        } label: {
                            Label("Back Up Now", systemImage: "arrow.up.circle")
                        }
                        .help("Back up now (⌘B)")
                    }
                }
            }
        }
        .noInitialFocus()
        .onAppear {
            controller.refreshEnvironment()
            // With the window open Kosha shows in the Dock and has a menu bar,
            // so the Backup menu and its shortcuts work.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
        .onDisappear {
            MacSystem.updateDockIcon()
        }
    }
}

/// A one-line message under the toolbar, with a close button.
struct NoticeBar: View {
    let text: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .font(.callout)
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .background(KoshaColor.card)
        .overlay(alignment: .bottom) { Rectangle().fill(KoshaColor.line).frame(height: 1) }
    }
}

/// A rounded panel, for History. The same look as KoshaCard.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        // The same card as the new screens, so History matches the dashboard.
        KoshaCard { content }
    }
}

/// A number with a caption under it.
struct Stat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
