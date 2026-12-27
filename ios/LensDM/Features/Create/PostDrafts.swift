import SwiftUI

/// A post that was started and kept for later.
struct PostDraft: Codable, Identifiable, Hashable {
    var id = UUID()
    var caption: String
    var photoCount: Int
    var hasSound: Bool
    var savedAt = Date.now
}

/// Drafts, only on this phone: one folder for each, in a folder for each account.
@Observable
final class DraftStore {
    /// Newest first.
    private(set) var drafts: [PostDraft] = []
    private var folder: URL?

    func open(_ profileID: String) {
        let folder = URL.applicationSupportDirectory.appending(path: "drafts/\(profileID)")
        self.folder = folder
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        drafts = all.compactMap { try? JSONDecoder().decode(PostDraft.self, from: Data(contentsOf: $0.appending(path: "draft.json"))) }
            .sorted { $0.savedAt > $1.savedAt }
    }

    /// The files stay for the next time this account signs in.
    func close() { (drafts, folder) = ([], nil) }

    /// Replaces the draft with the same ID.
    func save(_ draft: PostDraft, photos: [Data], sound: Data?) throws {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        // Complete before it replaces the old one.
        let new = folder.appending(path: "new-\(draft.id.uuidString)"), place = folder.appending(path: draft.id.uuidString)
        let files = FileManager.default
        try? files.removeItem(at: new)
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        do {
            for (i, jpeg) in photos.enumerated() { try jpeg.write(to: new.appending(path: "\(i).jpg"), options: .completeFileProtection) }
            try sound?.write(to: new.appending(path: "sound.m4a"), options: .completeFileProtection)
            if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
            try JSONEncoder().encode(draft).write(to: new.appending(path: "draft.json"), options: .completeFileProtection)
            try files.moveItem(at: new, to: place)
        } catch {
            try? files.removeItem(at: new)
            throw error
        }
        drafts.removeAll { $0.id == draft.id }
        drafts.insert(draft, at: 0)
    }

    func photo(_ i: Int, of draft: PostDraft) -> Data? { file("\(i).jpg", of: draft) }
    func sound(of draft: PostDraft) -> Data? { draft.hasSound ? file("sound.m4a", of: draft) : nil }

    private func file(_ name: String, of draft: PostDraft) -> Data? {
        folder.flatMap { try? Data(contentsOf: $0.appending(path: "\(draft.id.uuidString)/\(name)")) }
    }

    func delete(_ draft: PostDraft) {
        if let folder { try? FileManager.default.removeItem(at: folder.appending(path: draft.id.uuidString)) }
        drafts.removeAll { $0.id == draft.id }
    }

    /// With the account.
    func deleteAll() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        drafts = []
    }
}

/// The drafts, from Settings and from a new post.
struct DraftsView: View {
    let open: (PostDraft) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors, drafts = app.drafts.drafts
        FormPage {
            if drafts.isEmpty {
                Text("You have no drafts.").textStyle(theme.type.body).foregroundStyle(c.mut)
                    .frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else {
                GroupedSection(footer: tr("Drafts are only on this phone.")) {
                    ForEach(drafts) { draft in
                        HStack(spacing: 12) {
                            Button { open(draft) } label: {
                                HStack(spacing: 12) {
                                    thumbnail(draft)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(draft.caption.isEmpty ? tr("No caption") : draft.caption)
                                            .textStyle(theme.type.body).foregroundStyle(draft.caption.isEmpty ? c.mut : c.fg).lineLimit(2)
                                        Text(ChatTime.short(draft.savedAt)).textStyle(theme.type.label).foregroundStyle(c.mut)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .combine)
                            }
                            Button("Delete draft", systemImage: "trash", role: .destructive) { withAnimation { app.drafts.delete(draft) } }
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless) // two buttons in one row
                    }
                }
            }
        }
        .pageHeader(tr("Drafts"))
    }

    private func thumbnail(_ draft: PostDraft) -> some View {
        ZStack {
            theme.colors.fill
            if let image = app.drafts.photo(0, of: draft).flatMap(UIImage.init) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(theme.colors.mut)
            }
        }
        .frame(width: 42, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}
