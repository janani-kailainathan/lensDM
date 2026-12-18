import SwiftUI

/// LDM, the matchmaking assistant: a floating glass card above the tab bar,
/// opened from its tab over any screen (see `assistantOverlay()`).
struct AssistantView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var draft = ""
    @FocusState private var focused: Bool

    /// LDM's mark: the brand colour into gold.
    private var gradient: LinearGradient {
        LinearGradient(colors: [theme.colors.pri, theme.colors.gold], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    private static let suggestions: [(String, Tone, String)] = [
        ("heart.fill", Tone.brand, "Who should I talk to today?"),
        ("cloud.moon.fill", Tone.gold, "What does Rajju mean?"),
        ("video.fill", Tone.verified, "Tips for my intro video"),
    ]

    var body: some View {
        let c = theme.colors
        let model = app.assistant
        VStack(spacing: 0) {
            header
            // Hugs its content until it reaches the card's maximum height,
            // then scrolls.
            ViewThatFits(in: .vertical) {
                thread
                ScrollViewReader { proxy in
                    ScrollView { thread }
                        .scrollDismissesKeyboard(.interactively)
                        .defaultScrollAnchor(.bottom)
                        .onChange(of: model.messages.count) { withAnimation { proxy.scrollTo("end") } }
                        .onChange(of: model.thinking) { withAnimation { proxy.scrollTo("end") } }
                }
            }
            composer
        }
    }

    private var thread: some View {
        let c = theme.colors
        let model = app.assistant
        return VStack(alignment: .leading, spacing: 8) {
            theirs("Hi \(app.me.name.split(separator: " ").first.map(String.init) ?? "there"), how can I help you today?")
            if model.messages.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Self.suggestions, id: \.2) { symbol, tint, text in
                        Button { ask(text) } label: {
                            Label {
                                Text(text).multilineTextAlignment(.leading)
                            } icon: {
                                Image(systemName: symbol).foregroundStyle(c.tone(tint))
                            }
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(c.fg)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .overlay(Capsule().strokeBorder(c.bd, lineWidth: 1))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 32)
            }
            ForEach(model.messages) { m in
                if m.mine { mine(m.text) } else { theirs(m.text) }
            }
            if model.thinking { typing }
            Color.clear.frame(height: 1).id("end")
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        let c = theme.colors
        let model = app.assistant
        return HStack(spacing: 10) {
            sparkle(size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("LDM").font(.system(size: 16, weight: .semibold)).foregroundStyle(c.fg)
                Text(model.thinking ? "Typing…" : "Your matchmaking assistant")
                    .font(.system(size: 12)).foregroundStyle(c.mut)
            }
            Spacer()
            if !model.messages.isEmpty {
                circleButton("square.and.pencil", "New chat") { model.reset() }
            }
            circleButton("xmark", "Close chat") { app.assistantOpen = false }
        }
        .padding(.leading, 14).padding(.trailing, 10)
        .padding(.top, 12).padding(.bottom, 10)
    }

    private func circleButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.colors.mut)
                .frame(width: 32, height: 32)
                .background(Circle().fill(theme.colors.fill))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func sparkle(size: CGFloat) -> some View {
        Image(systemName: "sparkles")
            .font(.system(size: size * 0.55))
            .foregroundStyle(theme.colors.pfg)
            .frame(width: size, height: size)
            .background(Circle().fill(gradient))
            .accessibilityHidden(true)
    }

    private func theirs(_ text: String) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            sparkle(size: 24)
            Text(text)
                .textStyle(theme.type.callout)
                .foregroundStyle(theme.colors.fg)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 6, bottomTrailingRadius: 18,
                                                   topTrailingRadius: 18, style: .continuous).fill(theme.colors.fill))
                .containerRelativeFrame(.horizontal, alignment: .leading) { w, _ in w * 0.8 }
            Spacer(minLength: 0)
        }
        .textSelection(.enabled)
    }

    private func mine(_ text: String) -> some View {
        HStack {
            Spacer(minLength: 60)
            Text(text)
                .textStyle(theme.type.callout)
                .foregroundStyle(theme.colors.pfg)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 6,
                                                   topTrailingRadius: 18, style: .continuous).fill(theme.colors.pri))
        }
    }

    private var typing: some View {
        HStack(alignment: .bottom, spacing: 8) {
            sparkle(size: 24)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(theme.colors.mut).frame(width: 7, height: 7)
                        .phaseAnimator([0.35, 1.0]) { dot, o in dot.opacity(o) } animation: { _ in
                            .easeInOut(duration: 0.5).delay(Double(i) * 0.15)
                        }
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 36)
            .background(Capsule().fill(theme.colors.fill))
            .accessibilityLabel("LDM is typing")
        }
    }

    private var composer: some View {
        let c = theme.colors
        let ready = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 6) {
            TextField("Ask about matches, horoscopes…", text: $draft, axis: .vertical)
                .font(.system(size: 16))
                .foregroundStyle(c.fg)
                .lineLimit(1...4)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit { ask(draft) }
                // Return sends rather than adding a new line.
                .onChange(of: draft) { _, text in
                    if text.hasSuffix("\n") { ask(String(text.dropLast())) }
                }
                .accessibilityLabel("Message LDM")
                .accessibilityIdentifier("ldm-composer")
            Button {
                if ready { ask(draft) } else { focused = true }
            } label: {
                Image(systemName: ready ? "arrow.up" : "mic")
                    .font(.system(size: 18, weight: ready ? .semibold : .regular))
                    .foregroundStyle(ready ? c.pfg : c.mut)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(ready ? c.pri : .clear))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ready ? "Send" : "Dictate")
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 23, style: .continuous).fill(c.fill))
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func ask(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        draft = ""
        Task { await app.assistant.send(t) }
    }
}

extension View {
    /// Shows the LDM card over this tab when it's open: the screen dims,
    /// and the card floats 12pt above the tab bar, which stays on top.
    func assistantOverlay() -> some View { modifier(AssistantOverlay()) }
}

private struct AssistantOverlay: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    if app.assistantOpen {
                        Color.black.opacity(0.32)
                            .ignoresSafeArea()
                            .onTapGesture { app.assistantOpen = false }
                            .accessibilityHidden(true)
                            .transition(.opacity)
                        CappedHeight(max: (geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom) * 0.58) {
                            AssistantView()
                        }
                            .glassEffect(.regular, in: .rect(cornerRadius: 30))
                            .shadow(color: .black.opacity(0.4), radius: 30, y: 20)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 12)
                            .transition(.scale(scale: 0.96, anchor: .bottom).combined(with: .opacity).combined(with: .offset(y: 24)))
                            .accessibilityAddTraits(.isModal)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .animation(.smooth(duration: 0.3), value: app.assistantOpen)
        }
    }
}

/// Sizes its content to fit, but no taller than `max`. Unlike
/// `.frame(maxHeight:)`, it doesn't grow to fill the space offered.
private struct CappedHeight: Layout {
    let max: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let height = min(proposal.height ?? max, max)
        return child.sizeThatFits(ProposedViewSize(width: proposal.width, height: height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
