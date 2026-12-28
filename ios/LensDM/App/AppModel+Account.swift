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
        if let last = services.account.lastKnown() {
            // The app opens at once, also when the server can't be reached.
            open(last, fromCopy: true)
            await catchUp()
        } else {
            await enter { try await self.services.account.restore() }
        }
    }

    private func open(_ account: AccountSnapshot, fromCopy: Bool) {
        isFromCopy = fromCopy
        apply(account, fromCopy: fromCopy)
        withAnimation(.easeInOut(duration: 0.3)) {
            tab = .home
            phase = .app
        }
        openTapped()
        Task { await notifier?.signedIn() }
        Task { await checkPlan() }
    }

    /// Replaces what this phone remembered with what the server has now.
    func catchUp() async {
        guard isFromCopy, !isCatchingUp else { return }
        isCatchingUp = true
        defer { isCatchingUp = false }
        while isFromCopy, phase == .app, let id = saved?.profile.id {
            let before = savedChanges
            // A failure shows where something is missing. The next connection
            // tries again.
            guard let state = try? await services.account.restore() else { return }
            guard phase == .app, saved?.profile.id == id else { return } // signed out meanwhile
            guard before == savedChanges else { continue } // the answer is older than a change
            switch state {
            case let .ready(new):
                guard new.profile.id == id else { return }
                isFromCopy = false
                update(new)
            case .needsPlan: planEnded()
            case .needsProfile: await enter { state }
            case .signedOut: break // told through onSignedOut
            }
            return
        }
    }

    /// The live connection is there, maybe after a time without the server.
    func connected() async {
        if feed.problem != nil { Task { await feed.refresh() } }
        guard isFromCopy else { return }
        await catchUp()
        Task { await notifier?.signedIn() }
        Task { await checkPlan() }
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
                horoscope = blankHoroscope(name: "", dateOfBirth: CalendarDay.firstBirthday)
                withAnimation(.smooth(duration: 0.3)) {
                    onboardingStep = 1
                    phase = .onboarding
                }
            case let .ready(account):
                open(account, fromCopy: false)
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

    private func apply(_ account: AccountSnapshot, fromCopy: Bool = false) {
        saved = account
        me = account.profile
        show(account.horoscope)
        verification = account.verification
        myPostCount = account.posts
        show(account.settings, language: !fromCopy) // the phone knows the language better
        matchPreferences = account.preferences
    }

    /// Like `apply`, but keeps what the person is changing right now.
    private func update(_ new: AccountSnapshot) {
        guard let old = saved else { return apply(new) }
        let editsHoroscope = horoscope != form(for: old)
        saved = new
        verification = new.verification
        myPostCount = new.posts
        if me == old.profile { me = new.profile } else { me.photos = new.profile.photos }
        if !editsHoroscope { show(new.horoscope) }
        if matchPreferences == old.preferences { matchPreferences = new.preferences }
        var shown = accountSettings
        shown.language = old.settings.language
        if shown == old.settings { show(new.settings) }
    }

    private func blankHoroscope(name: String, dateOfBirth: Date) -> Horoscope {
        var h = Horoscope(nameAtBirth: name, dateOfBirth: dateOfBirth, timeOfBirth: dateOfBirth, placeOfBirth: "")
        h.timeIsSet = false
        useSavedSystems(&h, otherwise: []) // nothing is chosen for them
        return h
    }

    private func show(_ s: SavedHoroscope?) {
        guard var account = saved else { return }
        account.horoscope = s
        horoscope = form(for: account)
        if let s { myChart = s.chart }
    }

    private func form(for account: AccountSnapshot) -> Horoscope {
        guard var details = account.horoscope?.details else {
            return blankHoroscope(name: account.profile.name, dateOfBirth: account.dateOfBirth)
        }
        useSavedSystems(&details, otherwise: Set(HoroscopeSystem.live)) // a chart from another phone
        return details
    }

    // MARK: Horoscope

    /// False while a real account has no birth details, so nothing to show.
    var hasChart: Bool { !isLive || saved?.horoscope != nil }

    /// The systems to choose from, and the chosen ones.
    var offeredSystems: [HoroscopeSystem] { isLive ? HoroscopeSystem.live : HoroscopeSystem.sample }
    var chosenSystems: [HoroscopeSystem] { offeredSystems.filter(horoscope.systems.contains) }

    /// Doesn't want horoscopes: no systems, so no scores.
    var isNonBeliever: Bool { isLive && horoscope.nonBeliever }
    var hasPreference: Bool { isNonBeliever || !chosenSystems.isEmpty }
    /// What the user chose, in one line.
    var systemNames: [String] { isNonBeliever ? [tr("Non-believer")] : chosenSystems.map(\.name) }

    func toggleNonBeliever() {
        horoscope.nonBeliever.toggle()
        horoscope.systems = hasChart && !horoscope.nonBeliever ? Set(offeredSystems) : []
        keepSystems()
    }

    /// With a chart, at least one stays chosen: only `toggleNonBeliever` removes all.
    func toggle(_ system: HoroscopeSystem) {
        if !horoscope.systems.contains(system) {
            horoscope.systems.insert(system)
        } else if chosenSystems.count > 1 || !hasChart {
            horoscope.systems.remove(system)
        }
        horoscope.nonBeliever = false
        keepSystems()
    }

    private func keepSystems() {
        guard isLive else { return }
        if horoscope.systems.isEmpty && !horoscope.nonBeliever {
            UserDefaults.standard.removeObject(forKey: Self.systemsKey)
        } else {
            UserDefaults.standard.set(horoscope.systems.map(\.rawValue), forKey: Self.systemsKey) // none for a non-believer
        }
    }

    /// The choice only changes what this phone shows, so it stays here.
    static let systemsKey = "horoscopeSystems"
    private func useSavedSystems(_ h: inout Horoscope, otherwise: Set<HoroscopeSystem>) {
        let saved = UserDefaults.standard.stringArray(forKey: Self.systemsKey)
        h.systems = saved.map { Set($0.compactMap(HoroscopeSystem.init)) } ?? otherwise
        h.nonBeliever = saved?.isEmpty == true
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
    /// The numbers on the user's own profile.
    func showFollows(followers: Int, following: Int) {
        (me.followers, me.following) = (followers, following)
        saved?.profile.followers = followers
        saved?.profile.following = following
    }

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
                        notifyInterests: prefs.notifyInterests, notifyMessages: prefs.notifyMessages,
                        contact: prefs.contact, showActivity: prefs.showActivity, hiddenWords: prefs.hiddenWords, quietHours: prefs.quietHours)
    }

    private func show(_ s: AccountSettings, language showsLanguage: Bool = true) {
        if !showsLanguage {
            // stays as it is
        } else if language != s.language, UserDefaults.standard.string(forKey: Self.languageKey) == s.language.rawValue {
            // Changed in iOS Settings since the last time, so the account follows.
            Task { await saveSettings() }
        } else {
            language = s.language
        }
        prefs.visibility = s.visibility
        prefs.paused = s.paused
        prefs.notifyInterests = s.notifyInterests
        prefs.notifyMessages = s.notifyMessages
        prefs.contact = s.contact
        prefs.showActivity = s.showActivity
        prefs.hiddenWords = s.hiddenWords
        prefs.quietHours = s.quietHours
    }

    func saveSettings() async {
        let chosen = accountSettings
        guard isLive, let old = saved?.settings, chosen != old else { return }
        do {
            try await services.account.save(chosen)
            saved?.settings = chosen
            if chosen.hiddenWords != old.hiddenWords {
                blocks += 1
                await feed.refresh()
            }
            if chosen.showActivity != old.showActivity { await chat?.loadThreads() }
        } catch is CancellationError { // a newer change is being saved
        } catch {
            show(old, language: false)
            // A language chosen in iOS Settings stays; the next start sends it again.
            if UserDefaults.standard.string(forKey: Self.languageKey) == chosen.language.rawValue { language = old.language }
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
            drafts.deleteAll()
            leave(message: tr("Your account is deleted."))
        } catch {
            showError(error)
        }
    }

    private func leave(message: String?) {
        saved = nil
        isFromCopy = false
        savingPreferences?.cancel()
        if isLive {
            feed.reset()
            inbox.reset()
            chat?.reset()
            drafts.close()
            plan?.reset()
            notifier?.signedOut()
            showsInboxTop = false
            (showsPlan, remindsOfPlan) = (false, false)
            UserDefaults.standard.removeObject(forKey: "planReminder")
            pendingChat = nil
            URLCache.shared.removeAllCachedResponses() // photos
            follows = []
            muted = []
            me = .blank
            verification = Verification()
            UserDefaults.standard.removeObject(forKey: Self.systemsKey)
            horoscope = blankHoroscope(name: "", dateOfBirth: CalendarDay.firstBirthday)
            myChart = MockData.myChart // for the sample people's scores
            LiveIDCheck.reopens = false
            prefs = SettingsPrefs()
            UserDefaults.standard.removeObject(forKey: Self.languageKey)
        }
        onboardingStep = 0
        tab = .home
        withAnimation { phase = .onboarding }
        if let message { showToast(message) }
    }
}
