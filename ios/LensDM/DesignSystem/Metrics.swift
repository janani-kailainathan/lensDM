import SwiftUI

/// Spacing, corner radii and control sizes, in points.
struct Metrics: Sendable {
    // Spacing
    var xxs: CGFloat = 4
    var xs: CGFloat = 6
    var s: CGFloat = 8
    var m: CGFloat = 12
    var l: CGFloat = 16
    var xl: CGFloat = 20
    var xxl: CGFloat = 24

    /// Horizontal padding of most screens.
    var screenPadding: CGFloat = 16

    // Corner radii
    var radiusS: CGFloat = 10
    var radiusM: CGFloat = 12
    var radiusL: CGFloat = 16
    var radiusSheet: CGFloat = 20
    /// Text fields and pill-card choices.
    var radiusField: CGFloat = 14

    // Control heights
    var field: CGFloat = 46
    var button: CGFloat = 50
    var buttonLarge: CGFloat = 52
    var buttonHero: CGFloat = 54
    var buttonCompact: CGFloat = 40
    /// Minimum tap target (Apple HIG).
    var tapTarget: CGFloat = 44
    /// Height of the bar under the screen content, excluding the home indicator.
    var tabBar: CGFloat = 50
}
