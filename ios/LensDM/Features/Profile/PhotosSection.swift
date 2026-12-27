import PhotosUI
import SwiftUI

/// Edit Profile: the person's photos. Changes are saved at once.
struct PhotosSection: View {
    static let limit = 6

    /// Shown under the photos instead of the usual text.
    var title: String? = nil
    var note: String?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var picked: PhotosPickerItem?
    @State private var busy = false
    @State private var choosing = false

    var body: some View {
        GroupedSection(header: title ?? tr("Photos"), footer: footer, uppercaseHeader: false) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(app.me.photos.enumerated()), id: \.element.id) { i, photo in
                    tile(photo, isMain: i == 0, number: i + 1)
                }
                if app.me.photos.count < Self.limit { addTile }
            }
            .padding(.vertical, 6)
            .disabled(busy)
            .photosPicker(isPresented: $choosing, selection: $picked, matching: .images)
            .onChange(of: picked) { _, item in
                guard let item else { return }
                picked = nil
                run {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await app.addPhoto(data)
                    } else {
                        app.showToast(tr("This photo can't be opened. Try another one."))
                    }
                }
            }
        }
    }

    private var footer: String {
        if let note { return note }
        return app.verification.status == .verified
            ? tr("Up to 6. New photos are checked before others see them.")
            : tr("Up to 6. The first one is your main photo.")
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task {
            await work()
            busy = false
        }
    }

    private func tile(_ photo: ProfilePhoto, isMain: Bool, number: Int) -> some View {
        Menu {
            if !isMain {
                Button("Make main photo", systemImage: "star") { run { await app.makeMainPhoto(photo) } }
            }
            Button("Delete photo", systemImage: "trash", role: .destructive) { run { await app.removePhoto(photo) } }
        } label: {
            frame { RemotePhoto(url: photo.url) }
                .overlay(alignment: .bottomLeading) {
                    if photo.status == "pending" { badge(tr("In review")) } else if isMain { badge(tr("Main")) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isMain ? "Main photo" : "Photo \(number)")
    }

    private var addTile: some View {
        Button { choosing = true } label: {
            frame {
                ZStack {
                    theme.colors.fill
                    if busy {
                        ProgressView()
                    } else {
                        Image(.add).font(.system(size: 24, weight: .medium)).foregroundStyle(theme.colors.pri)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add photo")
    }

    private func frame<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay { content() }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }

    private func badge(_ text: String) -> some View {
        Text(text).textStyle(theme.type.badge)
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(.black.opacity(0.55)))
            .padding(6)
    }
}

/// A photo from the server, filling its frame.
struct RemotePhoto: View {
    let url: URL
    @Environment(\.theme) private var theme

    var body: some View {
        RemoteImage(url: url) { phase in
            if case let .loaded(image) = phase {
                image.resizable().scaledToFill()
            } else {
                theme.colors.fill
            }
        }
    }
}
