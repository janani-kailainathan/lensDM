import SwiftUI

/// The account on the backend: starting, signing in, and saving changes.
extension AppModel {
    /// False for the prototype's sample data.
    var isLive: Bool { services.account.isLive }

    /// Finds out where to begin. Also "Try again" when that failed.
    func start() async {
        guard isLive else { return await load() }
        services.account.onSignedOut { [weak self] in
            self?.leave(message: "Please sign in again.")
        }
        phase = .loading
        await enter { try await self.services.account.restore() }
        await load()
    }

    func signInForTesting(name: String) async {
        await enter { try await self.services.account.signInForTesting(name: name) }
    }

    private func enter(_ signIn: () async throws -> AccountState) async {
        do {
            switch try await signIn() {
            case .signedOut:
                phase = .onboarding
            case .needsProfile:
                me = .blank
                horoscope.dateOfBirth = .now // so that nobody keeps a made-up birthday
                withAnimation(.smooth(duration: 0.3)) {
                    onboardingStep = 1
                    phase = .onboarding
                }
            case let .ready(account):
                apply(account)
                withAnimation(.easeInOut(duration: 0.3)) {
                    tab = .home
                    phase = .app
                }
            }
        } catch {
            // Starting the app needs a page with "Try again"; on the sign-in
            // page the buttons are still there.
            if phase == .onboarding { showError(error) } else { phase = .problem(error.localizedDescription) }
        }
    }

    func showError(_ error: Error) {
        guard !(error is CancellationError) else { return }
        Haptics.warning()
        showToast(error.localizedDescription)
    }

    private func apply(_ account: AccountSnapshot) {
        saved = account
        me = account.profile
        horoscope.dateOfBirth = account.dateOfBirth
        horoscope.nameAtBirth = account.profile.name
        verification.status = account.verified ? .verified : .none
        myPostCount = account.posts
        show(account.settings)
    }

    // MARK: Profile

    /// Saves the profile. True when it worked; otherwise a toast says why.
    func saveProfile() async -> Bool {
        do {
            me.handle = me.handle.trimmingCharacters(in: .whitespaces).lowercased()
            let account = try await services.account.save(me, dateOfBirth: horoscope.dateOfBirth)
            if isLive { apply(account) }
            return true
        } catch {
            showError(error)
            return false
        }
    }

    /// The end of sign-up with a real account.
    func finishSignUp() async {
        let chosen = language
        guard await saveProfile() else { return }
        language = chosen
        await saveSettings()
        withAnimation(.easeInOut(duration: 0.3)) {
            tab = .home
            phase = .app
        }
        showToast("Welcome, \(me.firstName)")
    }

    /// Forgets changes to the profile that were not saved with Done.
    func revertUnsavedProfile() {
        guard let saved else { return }
        me = saved.profile
        horoscope.dateOfBirth = saved.dateOfBirth
    }

    func saveSeeking() async {
        guard isLive, me.seeking != saved?.profile.seeking else { return }
        do {
            try await services.account.save(seeking: me.seeking)
            saved?.profile.seeking = me.seeking
        } catch {
            if let old = saved?.profile.seeking { me.seeking = old }
            showError(error)
        }
    }

    // MARK: Photos

    func addPhoto(_ data: Data) async {
        await changePhotos { try await self.services.account.addPhoto(PhotoPreparer.jpeg(from: data)) }
    }

    func removePhoto(_ photo: ProfilePhoto) async {
        await changePhotos { try await self.services.account.removePhoto(photo.id) }
    }

    func makeMainPhoto(_ photo: ProfilePhoto) async {
        let ids = [photo.id] + me.photos.map(\.id).filter { $0 != photo.id }
        await changePhotos { try await self.services.account.orderPhotos(ids) }
    }

    private func changePhotos(_ change: () async throws -> [ProfilePhoto]) async {
        do {
            let photos = try await change()
            me.photos = photos
            saved?.profile.photos = photos
        } catch {
            showError(error)
        }
    }

    // MARK: Settings

    /// The settings that the server keeps, as chosen on this phone.
    var accountSettings: AccountSettings {
        AccountSettings(language: language, visibility: prefs.visibility, paused: prefs.paused,
                        notifyInterests: prefs.notifyInterests, notifyMessages: prefs.notifyMessages)
    }

    private func show(_ s: AccountSettings) {
        language = s.language
        prefs.visibility = s.visibility
        prefs.paused = s.paused
        prefs.notifyInterests = s.notifyInterests
        prefs.notifyMessages = s.notifyMessages
    }

    func saveSettings() async {
        let chosen = accountSettings
        guard isLive, let old = saved?.settings, chosen != old else { return }
        do {
            try await services.account.save(chosen)
            saved?.settings = chosen
        } catch is CancellationError { // a newer change is being saved
        } catch {
            show(old)
            showError(error)
        }
    }

    // MARK: Leaving

    func signOut() async {
        await services.account.signOut()
        leave(message: nil)
    }

    /// True when the account is gone.
    func deleteAccount() async {
        do {
            try await services.account.deleteAccount()
            leave(message: "Your account is deleted.")
        } catch {
            showError(error)
        }
    }

    private func leave(message: String?) {
        saved = nil
        if isLive {
            me = .blank
            verification = Verification()
            prefs = SettingsPrefs()
            language = .english
        }
        onboardingStep = 0
        tab = .home
        withAnimation { phase = .onboarding }
        if let message { showToast(message) }
    }
}
