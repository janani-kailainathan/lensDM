import SwiftUI

/// The account on the backend: starting, signing in, and saving changes.
extension AppModel {
    /// False for the prototype's sample data.
    var isLive: Bool { services.account.isLive }

    /// Finds out where to begin. Also "Try again" when that failed.
    func start() async {
        guard isLive else { return await load() }
        services.account.onSignedOut { [weak self] in
            self?.leave(message: tr("Please sign in again."))
        }
        phase = .loading
        await enter { try await self.services.account.restore() }
    }

    func signInForTesting(name: String) async {
        await enter { try await self.services.account.signInForTesting(name: name) }
    }

    private func enter(_ signIn: () async throws -> AccountState) async {
        do {
            var state = try await signIn()
            if case .needsPlan = state { // unless this phone knows of a payment that the server doesn't
                await plan?.refresh()
                if plan?.info?.active == true { state = try await services.account.restore() }
            }
            switch state {
            case .needsPlan:
                withAnimation(.easeInOut(duration: 0.3)) { phase = .plan }
            case .signedOut:
                phase = .onboarding
            case .needsProfile:
                me = .blank
                choseGender = false
                horoscope = blankHoroscope(name: "", dateOfBirth: .now) // so that nobody keeps a made-up birthday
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
                openTapped()
                Task { await notifier?.signedIn() }
                Task { await checkPlan() }
            }
        } catch {
            // Starting the app needs a page with "Try again"; on the sign-in
            // page the buttons are still there.
            if phase == .onboarding { showError(error) } else { phase = .problem(error.localizedDescription) }
        }
    }

    /// The server refused something because the plan has ended.
    func planEnded() {
        guard phase == .app else { return }
        phase = .loading // the page is gone, so this happens once
        (createRequest, showsPlan, remindsOfPlan) = (nil, false, false)
        Task { await start() }
    }

    /// Asks for the plan, and reminds the person at most once a day.
    func checkPlan() async {
        guard let plan, phase == .app || phase == .plan else { return }
        await plan.refresh() // PlanView opens the app if it was paid meanwhile
        guard phase == .app, let info = plan.info else { return }
        if !info.active { return planEnded() }
        let key = "planReminder", today = CalendarDay.text(.now)
        guard info.needsAttention, !showsPlan, UserDefaults.standard.string(forKey: key) != today else { return }
        UserDefaults.standard.set(today, forKey: key)
        remindsOfPlan = true
    }

    func showError(_ error: Error) {
        guard !(error is CancellationError) else { return }
        Haptics.warning()
        showToast(error.localizedDescription)
    }

    private func apply(_ account: AccountSnapshot) {
        saved = account
        me = account.profile
        show(account.horoscope)
        verification = account.verification
        myPostCount = account.posts
        show(account.settings)
        matchPreferences = account.preferences
    }

    private func blankHoroscope(name: String, dateOfBirth: Date) -> Horoscope {
        var h = Horoscope(nameAtBirth: name, dateOfBirth: dateOfBirth, timeOfBirth: dateOfBirth, placeOfBirth: "")
        h.timeIsSet = false
        h.systems = Self.savedSystems
        return h
    }

    private func show(_ s: SavedHoroscope?) {
        guard let saved else { return }
        if let s {
            horoscope = s.details
            horoscope.systems = Self.savedSystems
            myChart = s.chart
        } else {
            horoscope = blankHoroscope(name: saved.profile.name, dateOfBirth: saved.dateOfBirth)
        }
    }

    // MARK: Horoscope

    /// False while a real account has no birth details, so nothing to show.
    var hasChart: Bool { !isLive || saved?.horoscope != nil }

    /// The systems to choose from, and the chosen ones.
    var offeredSystems: [HoroscopeSystem] { isLive ? HoroscopeSystem.live : HoroscopeSystem.sample }
    var chosenSystems: [HoroscopeSystem] { offeredSystems.filter(horoscope.systems.contains) }

    /// At least one always stays chosen.
    func toggle(_ system: HoroscopeSystem) {
        if !horoscope.systems.contains(system) {
            horoscope.systems.insert(system)
        } else if chosenSystems.count > 1 {
            horoscope.systems.remove(system)
        }
        if isLive { UserDefaults.standard.set(horoscope.systems.map(\.rawValue), forKey: Self.systemsKey) }
    }

    /// The choice only changes what this phone shows, so it stays here.
    private static let systemsKey = "horoscopeSystems"
    private static var savedSystems: Set<HoroscopeSystem> {
        let chosen = (UserDefaults.standard.stringArray(forKey: systemsKey) ?? []).compactMap(HoroscopeSystem.init)
        return chosen.isEmpty ? Set(HoroscopeSystem.live) : Set(chosen)
    }

    /// Saves birth details; the server works out the charts.
    func saveHoroscope() async -> Bool {
        do {
            let new = try await services.account.save(horoscope)
            if let new {
                saved?.horoscope = new
                show(new)
            }
            await refreshChart()
            return true
        } catch {
            showError(error)
            return false
        }
    }

    /// Saves only who sees the charts, not birth details being typed.
    func saveChartVisibility(_ v: Horoscope.Visibility) async {
        guard isLive, let old = saved?.horoscope?.details, old.visibility != v else { return }
        var details = old
        details.visibility = v
        do {
            saved?.horoscope = try await services.account.save(details)
        } catch {
            horoscope.visibility = old.visibility
            showError(error)
        }
    }

    // MARK: ID check

    func submit(_ id: IDSubmission) async throws {
        verification = try await services.account.submit(id)
        saved?.verification = verification
        Haptics.success()
        showToast(tr("Sent. We'll check it within 24 hours."))
    }

    /// The decision may have come while the app was away.
    func refreshVerification() async {
        guard isLive, saved != nil, verification.status == .pending,
              let new = try? await services.account.verification() else { return }
        verification = new
        saved?.verification = new
        saved?.verified = new.status == .verified
        if new.status == .verified { showToast(tr("You're verified")) }
    }

    /// Verified people can't change what was on their ID.
    var isLocked: Bool { isLive && verification.status == .verified }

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

    /// "About you" at sign-up with a real account.
    func finishSignUp() async {
        let chosen = language
        guard await saveProfile() else { return }
        language = chosen
        await saveSettings()
        nextOnboardingStep()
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
            await feed.refresh() // others fit now
        } catch {
            if let old = saved?.profile.seeking { me.seeking = old }
            showError(error)
        }
    }

    /// Saves shortly after the last change, also when the page was left.
    func matchPreferencesChanged() {
        savingPreferences?.cancel()
        savingPreferences = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, isLive, let old = saved?.preferences, matchPreferences != old else { return }
            let chosen = matchPreferences
            do {
                try await services.account.save(chosen)
                saved?.preferences = chosen
                await feed.refresh() // others fit now
            } catch is CancellationError { // a newer change is being saved
            } catch {
                matchPreferences = old
                showError(error)
            }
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
        if language != s.language, UserDefaults.standard.string(forKey: Self.languageKey) == s.language.rawValue {
            // Changed in iOS Settings since the last time, so the account follows.
            Task { await saveSettings() }
        } else {
            language = s.language
        }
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
            leave(message: tr("Your account is deleted."))
        } catch {
            showError(error)
        }
    }

    private func leave(message: String?) {
        saved = nil
        savingPreferences?.cancel()
        if isLive {
            feed.reset()
            inbox.reset()
            chat?.reset()
            plan?.reset()
            notifier?.signedOut()
            showsInboxTop = false
            (showsPlan, remindsOfPlan) = (false, false)
            UserDefaults.standard.removeObject(forKey: "planReminder")
            pendingChat = nil
            follows = []
            me = .blank
            verification = Verification()
            horoscope = blankHoroscope(name: "", dateOfBirth: .now)
            myChart = MockData.myChart // for the sample people's scores
            UserDefaults.standard.removeObject(forKey: Self.systemsKey)
            prefs = SettingsPrefs()
            UserDefaults.standard.removeObject(forKey: Self.languageKey)
        }
        onboardingStep = 0
        tab = .home
        withAnimation { phase = .onboarding }
        if let message { showToast(message) }
    }
}
