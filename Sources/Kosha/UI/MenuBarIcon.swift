import AppKit
import KoshaKit
import SwiftUI

/// The menu-bar icon. A template image, so macOS colours it for light and dark menu bars:
///   folder with a check     everything is current
///   ring that fills         copying (5 % steps, so the menu bar redraws rarely)
///   folder with "!"         a folder needs attention or the last backup failed
///   folder with pause bars  scheduled backups are paused
struct MenuBarIcon: View {
    @ObservedObject var controller: BackupController

    var body: some View {
        Image(nsImage: Self.image(for: glyph))
            .accessibilityLabel("Kosha: \(controller.overallStatus.title)")
    }

    private var glyph: Glyph {
        if controller.isRunning {
            let f = controller.progress.fraction
            return .ring(f.map { (($0 * 20).rounded() / 20) })
        }
        switch controller.overallStatus.state {
        case .paused: return .folder(.pause)
        case .attention: return .folder(.alert)
        case .copying: return .ring(nil)
        case .upToDate, .notYet: return .folder(.check)
        }
    }

    nonisolated enum Badge: Hashable, Sendable { case check, alert, pause }
    nonisolated enum Glyph: Hashable, Sendable { case folder(Badge), ring(Double?) }

    private static var cache: [Glyph: NSImage] = [:]

    static func image(for glyph: Glyph) -> NSImage {
        if let hit = cache[glyph] { return hit }
        let size = NSSize(width: 20, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            switch glyph {
            case .folder(let badge):
                drawFolder(in: rect)
                drawBadge(badge, in: rect)
            case .ring(let fraction):
                let r = NSRect(x: 3, y: 1, width: 14, height: 14) // grid: ok (drawing)
                let track = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1))
                track.lineWidth = 2
                NSColor.black.withAlphaComponent(0.3).setStroke()
                track.stroke()
                let arc = NSBezierPath()
                let centre = NSPoint(x: r.midX, y: r.midY)
                let end = 90 - 360 * CGFloat(fraction ?? 0.25)
                arc.appendArc(withCenter: centre, radius: 6, startAngle: 90, endAngle: end, clockwise: true)
                arc.lineWidth = 2
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }
            return true
        }
        image.isTemplate = true
        cache[glyph] = image
        return image
    }

    /// A simple folder outline: tab on the top left.
    nonisolated private static func drawFolder(in rect: NSRect) {
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineJoinStyle = .round
        path.move(to: NSPoint(x: 2.5, y: 2.5))
        path.line(to: NSPoint(x: 17.5, y: 2.5))
        path.line(to: NSPoint(x: 17.5, y: 11.5))
        path.line(to: NSPoint(x: 9.5, y: 11.5))
        path.line(to: NSPoint(x: 8, y: 13.5))
        path.line(to: NSPoint(x: 2.5, y: 13.5))
        path.close()
        path.stroke()
    }

    nonisolated private static func drawBadge(_ badge: Badge, in rect: NSRect) {
        switch badge {
        case .check:
            let p = NSBezierPath()
            p.lineWidth = 1.6
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            p.move(to: NSPoint(x: 6.5, y: 7))
            p.line(to: NSPoint(x: 9, y: 4.8))
            p.line(to: NSPoint(x: 13.5, y: 9.2))
            p.stroke()
        case .alert:
            NSBezierPath(roundedRect: NSRect(x: 9.2, y: 6.3, width: 1.6, height: 3.8), xRadius: 0.8, yRadius: 0.8).fill() // grid: ok (drawing)
            NSBezierPath(ovalIn: NSRect(x: 9.2, y: 3.9, width: 1.6, height: 1.6)).fill() // grid: ok (drawing)
        case .pause:
            NSBezierPath(roundedRect: NSRect(x: 7.6, y: 4.5, width: 1.7, height: 5), xRadius: 0.6, yRadius: 0.6).fill() // grid: ok (drawing)
            NSBezierPath(roundedRect: NSRect(x: 10.7, y: 4.5, width: 1.7, height: 5), xRadius: 0.6, yRadius: 0.6).fill() // grid: ok (drawing)
        }
    }
}
