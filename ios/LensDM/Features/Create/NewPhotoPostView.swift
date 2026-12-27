import PhotosUI
import SwiftUI

/// A new post on the server: 1 to 10 photos and a caption.
struct NewPhotoPostView: View {
    static let limit = 10
    static let captionLimit = 500

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    private struct Photo: Identifiable {
        let id = UUID()
        let jpeg: Data
        let image: UIImage
    }

    @State private var photos: [Photo] = []
    @State private var caption = ""
    @State private var picked: [PhotosPickerItem] = []
    @State private var choosing = false
    @State private var choosingSource = false
    @State private var camera: Capture?
    @State private var busy = false
    @State private var posting = false
    @State private var confirmsClose = false

    var body: some View {
        let c = theme.colors
        let left = Self.captionLimit - caption.unicodeScalars.count // counted like the server
        let ready = !photos.isEmpty && left >= 0 && !busy && !posting
        NavigationStack {
            FormPage {
                GroupedSection(header: tr("Photos"), footer: tr("Up to 10. Everyone on LensDM can see your posts. The place where a photo was taken is removed."),
                               uppercaseHeader: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(Array(photos.enumerated()), id: \.element.id) { i, photo in tile(photo, number: i + 1) }
                        if photos.count < Self.limit { addTile }
                    }
                    .padding(.vertical, 6)
                    .photosPicker(isPresented: $choosing, selection: $picked, maxSelectionCount: Self.limit - photos.count,
                                  selectionBehavior: .ordered, matching: .images)
                    .onChange(of: picked) { _, items in
                        guard !items.isEmpty else { return }
                        picked = []
                        add(items)
                    }
                }
                GroupedSection(header: tr("Caption"), footer: left < 100 ? tr("\(left) characters left") : nil, uppercaseHeader: false) {
                    TextField("Write something (optional)", text: $caption, axis: .vertical)
                        .textStyle(theme.type.body).foregroundStyle(c.fg)
                        .lineLimit(3...8)
                }
            }
            .disabled(posting)
            .safeAreaBar(edge: .bottom) {
                Button(posting ? "Posting…" : "Post") {
                    posting = true
                    Task {
                        _ = await app.publish(caption: caption, photos: photos.map(\.jpeg))
                        posting = false
                    }
                }
                .buttonStyle(.ld(.primary, size: .large, enabled: ready))
                .disabled(!ready)
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
            .navigationTitle("New post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .close) {
                        if photos.isEmpty && caption.isEmpty { dismiss() } else { confirmsClose = true }
                    }
                    .disabled(posting)
                    .confirmationDialog("Discard this post?", isPresented: $confirmsClose, titleVisibility: .visible) {
                        Button("Discard", role: .destructive) { dismiss() }
                    }
                }
            }
        }
        .tint(c.pri)
        .fullScreenCover(item: $camera) { capture in
            CameraCapture(capture: capture) { file in
                camera = nil
                if case let .photo(data) = file {
                    busy = true
                    Task { await add(data); busy = false }
                }
            }
            .ignoresSafeArea()
        }
    }

    private func tile(_ photo: Photo, number: Int) -> some View {
        Menu {
            if number > 1 {
                Button("Move to front", systemImage: "arrow.left.to.line") {
                    withAnimation { photos.insert(photos.remove(at: number - 1), at: 0) }
                }
            }
            Button("Remove", systemImage: "trash", role: .destructive) {
                withAnimation { photos.removeAll { $0.id == photo.id } }
            }
        } label: {
            frame { Image(uiImage: photo.image).resizable().scaledToFill() }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo \(number)")
    }

    private var addTile: some View {
        // Not a Menu: alone in a form row, it gets an empty row-wide target.
        Button {
            if Capture.photo.hasCamera { choosingSource = true } else { choosing = true }
        } label: {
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
        .disabled(busy)
        .accessibilityLabel("Add photos")
        .confirmationDialog("Add photos", isPresented: $choosingSource) {
            Button("Choose photos") { choosing = true }
            Button("Take a photo", action: openCamera)
        }
    }

    private func frame<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay { content() }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }

    private func openCamera() {
        Task {
            if await Capture.allowed(video: false) {
                camera = .photo
            } else {
                app.showToast(tr("Allow the camera in Settings › Apps › LensDM."))
            }
        }
    }

    private func add(_ items: [PhotosPickerItem]) {
        busy = true
        Task {
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await add(data)
                } else {
                    app.showToast(tr("One photo can't be opened."))
                }
            }
            busy = false
        }
    }

    private func add(_ data: Data) async {
        do {
            let jpeg = try await PhotoPreparer.jpeg(from: data)
            guard photos.count < Self.limit, let image = UIImage(data: jpeg) else { return }
            photos.append(Photo(jpeg: jpeg, image: image))
        } catch {
            app.showError(error)
        }
    }
}
