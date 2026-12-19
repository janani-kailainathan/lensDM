import SwiftUI

/// LDM, the matchmaking assistant: its own tab, on the right of the tab
/// bar. A full-screen chat with a native navigation bar. (A full redesign
/// of LDM is planned.)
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
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView { thread }
                    .scrollDismissesKeyboard(.interactively)
                    .defaultScrollAnchor(.bottom)
                    .onChange(of: model.messages.count) { withAnimation { proxy.scrollTo("end") } }
                    .onChange(of: model.thinking) { withAnimation { proxy.scrollTo("end") } }
            }
            .safeAreaBar(edge: .bottom) { composer }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("LDM")
            .navigationSubtitle(model.thinking ? "Typing…" : "Your matchmaking assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.messages.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New chat", systemImage: "square.and.pencil") { model.reset() }
                    }
                }
            }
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
