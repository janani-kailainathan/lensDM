import SwiftUI

/// Real people and posts: what the app does besides showing them.
extension AppModel {
    func isMe(_ creator: Creator) -> Bool { creator.handle == me.handle }

    /// Follows or unfollows on the server. The button changes at once, and
    /// back if that fails.
    func setFollowing(_ creator: Creator, _ on: Bool) {
        guard let social = services.social, let id = creator.profileID else { return }
        guard on != isFollowing(creator) else { return }
        if on { follows.insert(creator.handle) } else { follows.remove(creator.handle) }
        showFollows(followers: me.followers, following: max(0, me.following + (on ? 1 : -1)))
        Task {
            do {
                _ = try await social.follow(on, id)
            } catch {
                if on { follows.remove(creator.handle) } else { follows.insert(creator.handle) }
                showFollows(followers: me.followers, following: max(0, me.following + (on ? -1 : 1)))
                showError(error)
            }
        }
    }

    func setSaved(_ post: Post, _ on: Bool) async {
        guard let social = services.social else { return }
        do {
            try await social.save(on, post.id)
            feed.setSaved(post, on)
            showToast(on ? tr("Saved. You'll find it under Me.") : tr("Removed from your saved posts"))
        } catch {
            showError(error)
        }
    }

    /// Whether this person's posts stay out of the feed.
    func setMuted(_ creator: Creator, _ on: Bool) async {
        guard let social = services.social, let id = creator.profileID else { return }
        do {
            try await social.mute(on, id)
            if on {
                muted.insert(creator.handle)
                feed.remove { $0.creator.handle == creator.handle }
                showToast(tr("You won't see posts from @\(creator.handle) in your feed"))
            } else {
                muted.remove(creator.handle)
                showToast(tr("Posts from @\(creator.handle) will show in your feed again"))
            }
            blocks += 1
        } catch {
            showError(error)
        }
    }

    /// Publishes photos, with or without a sound. True when it worked.
    func publish(caption: String, photos: [Data], sound: Data? = nil) async -> Bool {
        guard let social = services.social else { return false }
        do {
            let post = try await social.publish(caption: caption.trimmingCharacters(in: .whitespacesAndNewlines), photos: photos, sound: sound)
            feed.insert(post)
            myPostCount += 1
            saved?.posts = myPostCount
            createRequest = nil
            tab = .home
            showToast(tr("Posted"))
            return true
        } catch {
            showError(error)
            return false
        }
    }

    // MARK: Requests and matches

    func sendRequest(to creator: Creator) async {
        await request { social in
            guard let id = creator.profileID else { return }
            inbox.add(try await social.sendRequest(to: id))
            Haptics.success()
            showToast(tr("Interest sent to \(creator.firstName)"))
            Task { await notifier?.ask() } // now there is an answer to wait for
        }
    }

    func withdrawRequest(to creator: Creator) async {
        await request { social in
            guard let sent = inbox.sentInterest(to: creator) else { return }
            try await social.withdraw(sent.id)
            inbox.remove(sent)
        }
    }

    func acceptRequest(_ interest: Interest) async {
        await request { social in
            inbox.add(try await social.accept(interest.id))
            Haptics.success()
            withAnimation(.spring(duration: 0.4)) { celebration = Celebration(name: interest.person.firstName) }
            await chat?.loadThreads()
        }
    }

    func declineRequest(_ interest: Interest) async {
        await request { social in
            try await social.decline(interest.id)
            inbox.remove(interest)
            showToast(tr("Declined. \(interest.person.firstName) gets no notification."))
        }
    }

    func unmatch(_ creator: Creator) async {
        await request { social in
            guard let match = inbox.match(with: creator) else { return }
            try await social.unmatch(match.id)
            inbox.remove(creator)
            chat?.remove(creator)
            showToast(tr("You're no longer matched"))
        }
    }

    /// Runs one of these. If the server refuses, things changed elsewhere, so
    /// this also loads the current state.
    private func request(_ work: (LiveSocialService) async throws -> Void) async {
        guard let social = services.social else { return }
        do {
            try await work(social)
        } catch let error as APIError where error.code == "verification_required" {
            asksToVerify = true
        } catch {
            showError(error)
            if (error as? APIError)?.code != nil { await inbox.load() }
        }
    }

    func delete(_ post: Post) async -> Bool {
        guard let social = services.social else { return false }
        do {
            try await social.delete(post.id)
            feed.remove { $0.id == post.id }
            myPostCount = max(0, myPostCount - 1)
            saved?.posts = myPostCount
            showToast(tr("Post deleted"))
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
            showToast(tr("Thanks. We'll look at this report."))
        } catch {
            showError(error)
        }
    }

    func report(_ creator: Creator, message: ChatEntry, reason: ReportReason) async {
        guard let social = services.social, let id = creator.profileID else { return }
        do {
            try await social.report(id, message: message.serverID, reason: reason)
            showToast(tr("Thanks. We'll look at this report."))
        } catch {
            showError(error)
        }
    }

    /// Something about requests or matches changed on the server.
    func refreshRequests() async {
        let asked = inbox.sentPending.map(\.person.handle)
        await inbox.load()
        if let yes = inbox.matches.first(where: { asked.contains($0.person.handle) }) {
            Haptics.success()
            showToast(tr("\(yes.person.firstName) accepted your interest"))
        }
    }

    /// Shows what a shared link is about, if this person may see it.
    func openLink() async {
        guard let link, let social = services.social else { return }
        do {
            switch link {
            case let .profile(id): linked = .profile(try await social.person(id).creator)
            case let .post(id):
                let post = try await social.post(id)
                feed.learn(.init(posts: [post], next: nil, followed: []))
                linked = .post(post)
            }
            tab = .home
        } catch is CancellationError { return // another link was opened
        } catch let error as APIError where error.code == "not_found" {
            showToast(tr("This link doesn't work any more, or you can't see what it shows."))
        } catch {
            showError(error)
        }
        self.link = nil
    }

    func block(_ creator: Creator) async -> Bool {
        guard let social = services.social, let id = creator.profileID else { return false }
        do {
            try await social.block(id)
            blocks += 1
            follows.remove(creator.handle)
            feed.remove { $0.creator.handle == creator.handle }
            inbox.remove(creator)
            chat?.remove(creator)
            showToast(tr("You blocked @\(creator.handle)"))
            return true
        } catch {
            showError(error)
            return false
        }
    }
}
