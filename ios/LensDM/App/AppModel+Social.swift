import SwiftUI

/// Real people and posts: what the app does besides showing them.
extension AppModel {
    func isMe(_ creator: Creator) -> Bool { creator.handle == me.handle }

    /// Follows or unfollows on the server. The button changes at once, and
    /// back if that fails.
    func setFollowing(_ creator: Creator, _ on: Bool) {
        guard let social = services.social, let id = creator.profileID else { return }
        if on { follows.insert(creator.handle) } else { follows.remove(creator.handle) }
        Task {
            do {
                _ = try await social.follow(on, id)
            } catch {
                if on { follows.remove(creator.handle) } else { follows.insert(creator.handle) }
                showError(error)
            }
        }
    }

    /// Publishes photos. True when it worked.
    func publish(caption: String, photos: [Data]) async -> Bool {
        guard let social = services.social else { return false }
        do {
            let post = try await social.publish(caption: caption.trimmingCharacters(in: .whitespacesAndNewlines), photos: photos)
            feed.insert(post)
            myPostCount += 1
            saved?.posts = myPostCount
            createRequest = nil
            tab = .home
            showToast("Posted")
            return true
        } catch {
            showError(error)
            return false
        }
    }

    func delete(_ post: Post) async -> Bool {
        guard let social = services.social else { return false }
        do {
            try await social.delete(post.id)
            feed.remove { $0.id == post.id }
            myPostCount = max(0, myPostCount - 1)
            saved?.posts = myPostCount
            showToast("Post deleted")
            return true
        } catch {
            showError(error)
            return false
        }
    }

    func report(_ creator: Creator, post: Post?, reason: ReportReason) async {
        guard let social = services.social, let id = creator.profileID else { return }
        do {
            try await social.report(id, post: post?.id, reason: reason)
            showToast("Thanks. We'll look at this report.")
        } catch {
            showError(error)
        }
    }

    func block(_ creator: Creator) async -> Bool {
        guard let social = services.social, let id = creator.profileID else { return false }
        do {
            try await social.block(id)
            follows.remove(creator.handle)
            feed.remove { $0.creator.handle == creator.handle }
            showToast("You blocked @\(creator.handle)")
            return true
        } catch {
            showError(error)
            return false
        }
    }
}
