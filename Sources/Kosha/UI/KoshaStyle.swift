import AppKit
import KoshaKit
import SwiftUI

/// Kosha's own colours. Warm off-white surfaces, one restrained green for
/// "healthy", amber for "needs attention". Buttons keep the Mac's accent.
enum KoshaColor {
    /// Healthy status, the logo, the selected settings page.
    static let green = Color(light: 0x017A53, dark: 0x3CC48F)
    static let greenSoft = Color(light: 0xE3F2EB, dark: 0x173328)
    /// Symbols on a green fill: white in light mode, dark ink on the brighter dark-mode green.
    static let onGreen = Color(light: 0xFFFFFF, dark: 0x0B2A1E)
    static let amber = Color(light: 0x9C5A00, dark: 0xF2A93B)
    static let amberSoft = Color(light: 0xFBF0DE, dark: 0x3A2C14)
    static let onAmber = Color(light: 0xFFFFFF, dark: 0x2A1A00)
    /// Window and popover background.
    static let surface = Color(light: 0xFAF8F4, dark: 0x1F1F21)
    /// Cards on the surface.
    static let card = Color(light: 0xFFFFFF, dark: 0x2A2A2D)
    static let line = Color(light: 0xE7E3DC, dark: 0x3A3A3E)
}

/// The Kosha mark: a green folder in front of a dark-green cloud, with an arrow
/// rising from the folder into the cloud. Resources/KoshaMark.png, and
/// KoshaMark-dark.png with lighter greens that stay visible on the dark surface
/// (design/kosha-mark.py draws both; build.sh copies them into the app).
/// A cloud symbol stands in if the files are missing (swift run).
struct KoshaMark: View {
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var colorScheme

    private static func load(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }
    private static let light = load("KoshaMark")
    private static let dark = load("KoshaMark-dark") ?? light

    var body: some View {
        Group {
            if let image = colorScheme == .dark ? Self.dark : Self.light {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "icloud.and.arrow.up.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(KoshaColor.green)
            }
        }
        .frame(width: size * 1.2, height: size * 1.2)
        .accessibilityHidden(true)
    }
}

/// "Kosha" with its mark, for the top of the setup window and the popover.
struct KoshaWordmark: View {
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: Space.sm) {
            KoshaMark(size: size)
            Text("Kosha")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kosha")
    }
}

/// The Finder icon of a folder (Desktop, Documents, ... keep their special icons).
struct FolderIcon: View {
    let path: String
    var size: CGFloat = 24

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A folder's status: a small icon and plain words ("Up to date").
struct StatusBadge: View {
    let state: FolderStatus.State
    let label: String

    var body: some View {
        HStack(spacing: Space.xs) {
            icon
            Text(label)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch state {
        case .upToDate:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(KoshaColor.green)
        case .copying:
            ProgressView().controlSize(.mini)
        case .waiting:
            Image(systemName: "clock").foregroundStyle(.secondary)
        case .needsAttention:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(KoshaColor.amber)
        case .notBackedUp:
            Image(systemName: "circle.dashed").foregroundStyle(.secondary)
        case .off:
            Image(systemName: "minus.circle").foregroundStyle(.tertiary)
        }
    }
}

/// The big round status mark at the top of the popover and dashboard.
struct OverallMark: View {
    let state: OverallStatus.State
    var fraction: Double?
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            switch state {
            case .upToDate:
                Circle().fill(KoshaColor.green)
                Image(systemName: "checkmark").font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(KoshaColor.onGreen)
            case .copying:
                ProgressRing(fraction: fraction, lineWidth: size * 0.12)
            case .attention:
                Circle().fill(KoshaColor.amber)
                Image(systemName: "exclamationmark").font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(KoshaColor.onAmber)
            case .paused:
                Circle().fill(Color.secondary.opacity(0.25))
                Image(systemName: "pause.fill").font(.system(size: size * 0.38, weight: .bold)).foregroundStyle(.secondary)
            case .notYet:
                Circle().strokeBorder(KoshaColor.green, style: StrokeStyle(lineWidth: 3, dash: [5, 4])) // grid: ok (drawing)
                Image(systemName: "arrow.up").font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(KoshaColor.green)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A green ring that fills as files copy. With no fraction yet, a quarter turns.
struct ProgressRing: View {
    var fraction: Double?
    var lineWidth: CGFloat = 6
    @ViewState private var spin = false
    /// With Reduce Motion on, the quarter ring stands still and the fill doesn't animate.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let turning = fraction == nil && !reduceMotion
        ZStack {
            Circle().stroke(KoshaColor.green.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: fraction.map { max(0.02, min(1, $0)) } ?? 0.25)
                .stroke(KoshaColor.green, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90 + (turning && spin ? 360 : 0)))
                .animation(reduceMotion ? nil
                           : fraction == nil ? .linear(duration: 1.2).repeatForever(autoreverses: false) : .easeOut(duration: 0.3),
                           value: fraction == nil ? (spin ? 1.0 : 0.0) : (fraction ?? 0))
        }
        .onAppear { spin = true }
    }
}

/// A rounded panel on the warm surface.
struct KoshaCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            content
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KoshaColor.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(KoshaColor.line, lineWidth: 1))
    }
}

/// The privacy note shown near setup and schedule controls.
struct PrivacyNote: View {
    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: "checkmark.shield")
                .foregroundStyle(KoshaColor.green)
            Text("Kosha copies files on your Mac. It never asks for your Microsoft password.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KoshaColor.greenSoft, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
    }
}
