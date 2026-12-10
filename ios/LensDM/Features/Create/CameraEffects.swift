import SwiftUI

/// Colour filters on the camera. Drawn as SwiftUI effects over the
/// placeholder viewfinder; the AVFoundation camera will apply the same looks
/// with Core Image.
enum CameraFilter: String, CaseIterable, Identifiable, ViewModifier {
    case normal, warm, cool, vivid, golden, fade, mono, noir
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    func body(content: Content) -> some View {
        switch self {
        case .normal: content
        case .warm: content.saturation(1.25).hueRotation(.degrees(-8)).colorMultiply(Color(hex: 0xFFF1DE))
        case .cool: content.saturation(1.1).hueRotation(.degrees(12)).brightness(0.03)
        case .vivid: content.saturation(1.6).contrast(1.1)
        case .golden: content.saturation(1.4).brightness(0.05).colorMultiply(Color(hex: 0xFFE2A8))
        case .fade: content.contrast(0.82).brightness(0.1).saturation(0.75)
        case .mono: content.grayscale(1).contrast(1.1)
        case .noir: content.grayscale(1).contrast(1.45).brightness(-0.1)
        }
    }
}

/// Text placed on a video or photo.
struct CameraText: Equatable {
    enum Style: String, CaseIterable { case classic = "Classic", serif = "Serif", type = "Type", round = "Round" }
    enum Alignment: CaseIterable { case center, leading, trailing }

    var text: String
    var style: Style = .classic
    var color: UInt32 = 0xFFFFFF
    var background = false
    var alignment: Alignment = .center
    /// Position as a fraction of the screen.
    var x: Double = 0.5
    var y: Double = 0.45

    static let colors: [(String, UInt32)] = [
        ("White", 0xFFFFFF), ("Black", 0x000000), ("Yellow", 0xFFD60A), ("Red", 0xFF453A),
        ("Blue", 0x0A84FF), ("Green", 0x30D158), ("Pink", 0xFF375F),
    ]

    var font: Font {
        switch style {
        case .classic: .system(size: 30, weight: .bold)
        case .serif: .system(size: 32, weight: .semibold, design: .serif)
        case .type: .system(size: 26, weight: .medium, design: .monospaced)
        case .round: .system(size: 30, weight: .heavy, design: .rounded)
        }
    }

    /// Text colour: with a background, black or white for contrast.
    var foreground: Color {
        guard background else { return Color(hex: color) }
        return [0xFFFFFF, 0xFFD60A, 0x30D158].contains(color) ? .black : .white
    }

    var textAlignment: TextAlignment {
        switch alignment {
        case .center: .center
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

/// Placed text, as it appears over the camera.
struct CameraTextLabel: View {
    let text: CameraText

    var body: some View {
        Text(text.text)
            .font(text.font)
            .foregroundStyle(text.foreground)
            .multilineTextAlignment(text.textAlignment)
            .padding(.horizontal, text.background ? 12 : 0)
            .padding(.vertical, text.background ? 6 : 0)
            .background {
                if text.background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: text.color)) }
            }
            .shadow(color: text.background ? .clear : .black.opacity(0.45), radius: 3, y: 1)
            .frame(maxWidth: 320)
    }
}

/// Full-screen text editor: type, then pick style, background, alignment and
/// colour.
struct TextEditorOverlay: View {
    @Binding var text: CameraText?
    @Binding var isPresented: Bool
    @State private var draft = CameraText(text: "")
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { isPresented = false }
                    .font(.system(size: 17))
                Spacer()
                Button("Done", action: commit)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 44)

            Spacer()
            TextField("Type something", text: $draft.text, axis: .vertical)
                .font(draft.font)
                .foregroundStyle(draft.foreground)
                .multilineTextAlignment(draft.textAlignment)
                .tint(draft.foreground)
                .focused($focused)
                .padding(.horizontal, draft.background ? 12 : 0)
                .padding(.vertical, draft.background ? 6 : 0)
                .background {
                    if draft.background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: draft.color)) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
                .accessibilityLabel("Text")
            Spacer()

            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Button {
                        let all = CameraText.Style.allCases
                        draft.style = all[(all.firstIndex(of: draft.style)! + 1) % all.count]
                    } label: {
                        Text(draft.style.rawValue).font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 16).frame(height: 36)
                            .background(Capsule().fill(.white.opacity(0.18)))
                    }
                    .accessibilityLabel("Font style: \(draft.style.rawValue)")
                    Button { draft.background.toggle() } label: {
                        Text("A").font(.system(size: 15, weight: .bold))
                            .foregroundStyle(draft.background ? .black : .white)
                            .frame(width: 36, height: 36)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(draft.background ? .white : .white.opacity(0.18)))
                    }
                    .accessibilityLabel("Background")
                    .accessibilityAddTraits(draft.background ? [.isSelected] : [])
                    Button {
                        let all = CameraText.Alignment.allCases
                        draft.alignment = all[(all.firstIndex(of: draft.alignment)! + 1) % all.count]
                    } label: {
                        Image(systemName: draft.alignment == .center ? "text.aligncenter" : draft.alignment == .leading ? "text.alignleft" : "text.alignright")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(.white.opacity(0.18)))
                    }
                    .accessibilityLabel("Alignment")
                }
                HStack(spacing: 10) {
                    ForEach(CameraText.colors, id: \.1) { name, hex in
                        let on = draft.color == hex
                        Button { draft.color = hex } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(.white.opacity(on ? 1 : 0.5), lineWidth: on ? 2.5 : 1.5))
                                .padding(2)
                        }
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(on ? [.isSelected] : [])
                    }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.bottom, 12)
        }
        .background(Color.black.opacity(0.55).ignoresSafeArea())
        .onAppear {
            draft = text ?? CameraText(text: "")
            focused = true
        }
    }

    private func commit() {
        let t = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            text = nil
        } else {
            draft.text = t
            text = draft
        }
        isPresented = false
    }
}
