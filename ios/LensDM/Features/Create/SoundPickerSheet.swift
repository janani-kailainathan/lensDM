import SwiftUI

/// Pick a background sound. Always drawn with the light palette, as in the
/// design.
struct SoundPickerSheet: View {
    @Binding var selection: Sound?
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private enum Tab: String, CaseIterable { case hot = "Hot", forYou = "For You", saved = "Saved", recent = "Recent" }

    @State private var tab: Tab = .forYou
    @State private var sounds: [Sound] = []
    @State private var saved: Set<String> = ["s3"]
    @State private var recent: [String] = ["s1"]

    var body: some View {
        let c = theme.colors
        let list: [Sound] = switch tab {
        case .hot: sounds.filter(\.isHot)
        case .forYou: sounds.filter(\.isForYou)
        case .saved: sounds.filter { saved.contains($0.id) }
        case .recent: recent.compactMap { id in sounds.first { $0.id == id } }
        }
        VStack(spacing: 0) {
            Capsule().fill(c.bdStrong.opacity(0.6)).frame(width: 40, height: 4).padding(.vertical, 9)
            HStack(spacing: 24) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Button { tab = t } label: {
                        Text(t.rawValue)
                            .textStyle(theme.type.h3)
                            .foregroundStyle(tab == t ? c.fg : c.mut)
                            .frame(maxHeight: .infinity)
                            .overlay(alignment: .bottom) { Capsule().fill(tab == t ? c.fg : .clear).frame(height: 3) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == t ? [.isSelected] : [])
                }
                Spacer()
                Button { app.showToast("Sound search is not built yet") } label: {
                    Image(.search).font(.system(size: 20)).foregroundStyle(c.fg)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search sounds")
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .overlay(alignment: .bottom) { Rectangle().fill(c.bd).frame(height: 1) }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list) { sound in row(sound) }
                    if list.isEmpty {
                        Text(tab == .saved ? "Tap the bookmark on a sound to save it here." : "Sounds you use will show up here.")
                            .textStyle(theme.type.body).foregroundStyle(c.mut)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24).padding(.vertical, 28)
                    }
                }
                .padding(.top, 6).padding(.bottom, 24)
            }
        }
        .background(c.card.ignoresSafeArea())
        .ldSheet(height: 430, background: c.card)
        .task { sounds = (try? await app.services.feed.sounds()) ?? [] }
    }

    private func row(_ sound: Sound) -> some View {
        let c = theme.colors
        let on = selection?.id == sound.id
        let isSaved = saved.contains(sound.id)
        return HStack(spacing: 12) {
            Button {
                selection = on ? nil : sound
                recent.removeAll { $0 == sound.id }
                recent.insert(sound.id, at: 0)
            } label: {
                HStack(spacing: 12) {
                    Stripes(a: Color(hex: sound.tint.a), b: Color(hex: sound.tint.b), width: 6)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay { Image(on ? .pause : .musicNote).font(.system(size: 19)).foregroundStyle(theme.media.fg) }
                        .overlay {
                            if on {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.media.accent, lineWidth: 3)
                                    .padding(-3)
                            }
                        }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            if on { Image(.equalizer).font(.system(size: 14)) }
                            Text(sound.title).textStyle(theme.type.h3).lineLimit(1)
                        }
                        .foregroundStyle(on ? c.pri : c.fg)
                        Text("\(sound.artist) · \(sound.posts) posts · \(sound.length)")
                            .textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? [.isSelected] : [])

            if on {
                Button { app.showToast("Trimming is not built yet") } label: {
                    Image(.stitch).font(.system(size: 20)).foregroundStyle(c.fg).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Trim sound")
            }
            Button {
                if isSaved { saved.remove(sound.id) } else { saved.insert(sound.id) }
            } label: {
                Image(isSaved ? .bookmarkFill : .bookmark).font(.system(size: 20))
                    .foregroundStyle(isSaved ? c.pri : c.fg).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSaved ? "Remove from saved" : "Save sound")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
        .background(on ? c.pop : .clear)
    }
}
