import SwiftUI

extension View {
    /// A tap outside the text field closes the keyboard. Buttons and rows still
    /// get their taps.
    func tapClosesKeyboard() -> some View { background(KeyboardDismissal()) }
}

/// SwiftUI's own tap gesture on a form would take the taps of its rows.
private struct KeyboardDismissal: UIViewRepresentable {
    func makeUIView(context: Context) -> Area { Area() }
    func updateUIView(_ view: Area, context: Context) {}

    final class Area: UIView, UIGestureRecognizerDelegate {
        private lazy var tap: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            return tap
        }()

        override func willMove(toWindow window: UIWindow?) {
            super.willMove(toWindow: window)
            tap.view?.removeGestureRecognizer(tap)
            window?.addGestureRecognizer(tap)
        }

        @objc private func tapped() { window?.endEditing(true) }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard bounds.contains(touch.location(in: self)), let field = window?.firstResponder else { return false }
            // Not another field, nor what stands beside this one: a send button, or .lens.
            if sequence(first: touch.view, next: { $0?.superview }).contains(where: { $0 is UITextInput }) { return false }
            let row = field.convert(field.bounds, to: nil).insetBy(dx: 0, dy: -12)
            return !(row.minY...row.maxY).contains(touch.location(in: nil).y)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

private extension UIView {
    var firstResponder: UIView? {
        if isFirstResponder { return self }
        for view in subviews { if let found = view.firstResponder { return found } }
        return nil
    }
}
