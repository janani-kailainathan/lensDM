import SwiftUI

/// Two overlapping rings with the overlap filled: LensDM's mark, and the
/// match button on the feed (Material Symbols "join_inner" in the prototype,
/// which has no SF Symbol equivalent).
struct VennGlyph: View {
    var lineWidth: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let d = min(size.height, size.width * 0.64)
            let y = (size.height - d) / 2
            let left = CGRect(x: size.width / 2 - d * 0.78, y: y, width: d, height: d)
                .insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            let right = CGRect(x: size.width / 2 - d * 0.22, y: y, width: d, height: d)
                .insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            let a = Path(ellipseIn: left), b = Path(ellipseIn: right)
            context.fill(a.intersection(b), with: .foreground)
            context.stroke(a, with: .foreground, lineWidth: lineWidth)
            context.stroke(b, with: .foreground, lineWidth: lineWidth)
        }
        .accessibilityHidden(true)
    }
}
