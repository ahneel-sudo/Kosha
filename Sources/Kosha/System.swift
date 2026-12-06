import AppKit
import IOKit.ps
import ServiceManagement
import UserNotifications

/// Small bridges to macOS: power, login item, notifications, the OneDrive app.
enum MacSystem {
    /// Kosha shows in the Dock (with its menu bar) while one of its windows is
    /// open, and goes back to the menu bar alone after the last one closes.
    /// Called when a window closes. Waits a moment: during its close animation
    /// the closing window still counts as visible.
    static func updateDockIcon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            MainActor.assumeIsolated {
                let open = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
                let policy: NSApplication.ActivationPolicy = open ? .regular : .accessory
                if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
            }
        }
    }

    /// True on the power adapter (or a Mac without a battery).
    static var onPowerAdapter: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return true }
        return (type as String) == kIOPSACPowerValue
    }

    static var oneDriveBundleIDs: Set<String> { ["com.microsoft.OneDrive", "com.microsoft.OneDrive-mac"] }

    /// The OneDrive app uploads what Kosha copies. Without it running, nothing leaves the Mac.
    static var oneDriveIsRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            oneDriveBundleIDs.contains(app.bundleIdentifier ?? "")
        }
    }

    static func openOneDriveApp() {
        for id in oneDriveBundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
                return
            }
        }
        NSWorkspace.shared.open(URL(string: "https://www.microsoft.com/microsoft-365/onedrive/download")!)
    }

    static var computerName: String {
        Host.current().localizedName ?? "My Mac"
    }

    // MARK: Open at login

    static var opensAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Returns an error message, or nil when it worked.
    static func setOpensAtLogin(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return "Could not change the login item: \(error.localizedDescription). Install Kosha in Applications and try again."
        }
    }

    // MARK: Notifications

    static func askForNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: Privacy settings

    static func openFilesAndFoldersSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!
        NSWorkspace.shared.open(url)
    }
}
