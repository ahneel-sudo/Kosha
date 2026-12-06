import SwiftUI

/// The spacing scale. Every padding, spacing, and size sits on a 4 pt grid
/// (tools/grid-lint.sh checks the numbers).
enum Space {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let section: CGFloat = 32
    /// Window and page margins.
    static let margin: CGFloat = 20
}

/// Corner radii, so views never hard-code them.
enum Radius {
    static let card: CGFloat = 12
    static let small: CGFloat = 8
}
