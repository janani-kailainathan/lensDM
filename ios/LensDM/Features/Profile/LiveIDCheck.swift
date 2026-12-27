import PhotosUI
import SwiftUI

/// The ID check of a real account: a document, its number, and a selfie video
/// with a spoken code. Someone at lensDM compares them (backend/IDENTITY.md).
/// Nothing chosen here is kept on the phone.
struct LiveIDCheck: View {
    let inSheet: Bool
    let done: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @State private var passport = false
    @State private var country = "LK"
    @State private var number = ""
    @State private var front: Data?
    @State private var back: Data?
    @State private var video: Data?
    @State private var capture: Capture?
    @State private var refused: Access?
    @State private var busy = false
    @State private var sending = false
    #if DEBUG
    @State private var libraryFor: Capture?
    @State private var picked: PhotosPickerItem?
    #endif

    /// iOS closes an app when its camera or microphone is switched in Settings.
    /// The next start, if soon, opens this page again.
    static var reopens: Bool {
        get { UserDefaults.standard.double(forKey: "idCheckReopens") > Date.now.timeIntervalSince1970 - 3600 }
        set { UserDefaults.standard.set(newValue ? Date.now.timeIntervalSince1970 : 0, forKey: "idCheckReopens") }
    }

    private var ready: Bool {
        missing.isEmpty
    }

    /// What is still to add, from the top of the page.
    private var missing: [String] {
        var list: [String] = []
        if app.me.photos.isEmpty { list.append(tr("Profile photo")) }
        if number.trimmingCharacters(in: .whitespaces).isEmpty { list.append(passport ? tr("Passport number") : tr("NIC number")) }
        if front == nil { list.append(passport ? tr("Passport photo page") : tr("Front of NIC")) }
        if !passport && back == nil { list.append(tr("Back of NIC")) }
        if video == nil { list.append(tr("Selfie video")) }
        return list
    }
    private var hasStarted: Bool { !number.isEmpty || front != nil || back != nil || video != nil }

    var body: some View {
        Group {
            switch app.verification.status {
            case .verified: result(Icon.verified.rawValue, tr("You're verified"), tr("People see the badge on your profile."))
            case .pending: result("hourglass", tr("We're checking your ID"), tr("This usually takes up to 24 hours. You can use the app in the meantime."))
            case .none, .rejected: form
            }
        }
        .accessAlert($refused) { Self.reopens = true }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Self.reopens = false } // iOS let the app live
        }
        .fullScreenCover(item: $capture) { capture in
            CameraCapture(capture: capture) { file in
                self.capture = nil
                if let file { keep(file, as: capture) }
            }
            .ignoresSafeArea()
        }
        #if DEBUG
        .photosPicker(isPresented: Binding(get: { libraryFor != nil && picked == nil }, set: { _ in }), selection: $picked,
                      matching: libraryFor?.isVideo == true ? .videos : .images)
        .onChange(of: picked) { _, item in
            guard let item, let capture = libraryFor else { return }
            libraryFor = nil
            picked = nil
            Task {
                if capture.isVideo {
                    if let movie = try? await item.loadTransferable(type: LibraryMovie.self) { keep(.video(movie.url), as: capture) }
                } else if let data = try? await item.loadTransferable(type: Data.self) {
                    keep(.photo(data), as: capture)
                }
            }
        }
        #endif
    }

    private func result(_ symbol: String, _ title: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(text))
            .background(theme.colors.bg.ignoresSafeArea())
            .stepButtons {
                Button(inSheet ? "Close" : "Continue", action: done).buttonStyle(.ld(.primary, size: .large))
            }
    }

    // MARK: Form

    private var form: some View {
        FormPage {
            StepTitle(title: tr("Get verified"), subtitle: tr("Only verified people can send interests and match. It keeps fake profiles out."))
            if let reason = app.verification.rejection {
                GroupedSection(header: tr("Last time")) {
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .textStyle(theme.type.body).foregroundStyle(theme.colors.fg)
                }
            }
            if app.me.photos.isEmpty { PhotosSection(title: tr("Profile photo"), note: tr("Add a photo of yourself first. We compare it with your video.")) }
            GroupedSection(header: tr("Your ID"), footer: tr("Your name and birthday in LensDM must be the ones on your ID.")) {
                FormPickerRow(title: tr("ID type"), selection: $passport, options: [false, true]) { $0 ? tr("Passport") : tr("NIC") }
                if passport {
                    Picker("Country", selection: $country) {
                        ForEach(Self.countries, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .textStyle(theme.type.body)
                }
                TextRow(title: passport ? tr("Passport number") : tr("NIC number"), text: $number,
                        prompt: tr("e.g. \(passport ? "N1234567" : "199812345678")"))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            }
            GroupedSection(header: tr("Photos of your ID"), separatorInset: 58) {
                row(passport ? tr("Passport photo page") : tr("Front of NIC"), symbol: Icon.idCard.rawValue, isOn: front != nil) { start(.front) }
                if !passport { row(tr("Back of NIC"), symbol: Icon.flip.rawValue, isOn: back != nil) { start(.back) } }
            }
            GroupedSection(header: tr("Selfie video"),
                           footer: tr("You'll see a 4-digit code. Say it out loud, then slowly turn your head left and right.\n\nOnly our reviewers see your ID and video. We delete them 30 days after the decision."),
                           separatorInset: 58) {
                row(tr("Selfie video"), symbol: "face.smiling.inverse", isOn: video != nil, action: startVideo)
            }
        }
        .disabled(busy || sending)
        .onChange(of: passport) { // the photos were of the other document
            number = ""
            front = nil
            back = nil
        }
        .stepButtons {
            if hasStarted, !missing.isEmpty {
                Text("Still needed: \(missing.formatted(.list(type: .and, width: .narrow).locale(Language.locale)))")
                    .textStyle(theme.type.footnote).foregroundStyle(theme.colors.mut)
                    .multilineTextAlignment(.center)
            }
            Button(sending ? "Sending…" : busy ? "Please wait…" : "Send for review", action: send)
                .buttonStyle(.ld(.primary, size: .large, enabled: ready && !busy && !sending))
                .disabled(!ready || busy || sending)
            Button(inSheet ? "Not now" : "Do this later", action: done)
                .buttonStyle(.stepSecondary)
                .disabled(sending)
        }
        .tint(theme.colors.pri)
    }

    private func row(_ label: String, symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        let c = theme.colors
        return Button(action: action) {
            HStack(spacing: 12) {
                SettingsIcon(systemName: symbol, tone: isOn ? .verified : .brand)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).textStyle(theme.type.body).foregroundStyle(c.fg)
                    Text(isOn ? "Added · tap to retake" : "Tap to open the camera")
                        .textStyle(theme.type.footnote).foregroundStyle(isOn ? c.ok : c.mut)
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "camera.fill")
                    .font(.system(size: isOn ? 22 : 19))
                    .foregroundStyle(isOn ? c.ok : c.pri)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Kept for the language they are in: a page body asks for them often.
    private static var countries: [(code: String, name: String)] {
        if named?.language != Language.current { named = (Language.current, countryNames()) }
        return named!.countries
    }
    private static var named: (language: AppLanguage, countries: [(code: String, name: String)])?

    private static func countryNames() -> [(code: String, name: String)] { Locale.Region.isoRegions
        .filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }
        .map { ($0.identifier, Language.locale.localizedString(forRegionCode: $0.identifier) ?? $0.identifier) }
        .sorted { $0.1.compare($1.1, locale: Language.locale) == .orderedAscending }
    }

    // MARK: Camera

    private func start(_ what: Capture) {
        guard what.hasCamera else {
            #if DEBUG
            libraryFor = what
            #else
            app.showToast(what.isVideo ? tr("This device can't record video.") : tr("This device has no camera."))
            #endif
            return
        }
        Task {
            // Both at once: a trip to Settings later would lose the photos.
            refused = await Capture.refused(video: true)
            if refused == nil { capture = what }
        }
    }

    /// Every recording has a new code, so an old video is of no use.
    private func startVideo() {
        busy = true
        Task {
            do {
                let code = try await app.services.account.verificationCode()
                video = nil
                start(.video(code: code))
            } catch {
                app.showError(error)
            }
            busy = false
        }
    }

    private func keep(_ file: Captured, as what: Capture) {
        busy = true
        Task {
            do {
                switch file {
                case let .photo(data):
                    let jpeg = try await PhotoPreparer.jpeg(from: data, maxSide: 2400, maxBytes: 5 << 20) // small print must stay readable
                    if what == .front { front = jpeg } else { back = jpeg }
                case let .video(url):
                    defer { try? FileManager.default.removeItem(at: url) }
                    video = try await VideoPreparer.mp4(from: url)
                }
            } catch {
                app.showError(error)
            }
            busy = false
        }
    }

    private func send() {
        guard let front, let video else { return }
        sending = true
        Task {
            do {
                try await app.submit(IDSubmission(isPassport: passport, country: passport ? country : "LK", number: number,
                                                  front: front, back: passport ? nil : back, video: video))
                if !inSheet { done() }
            } catch {
                if (error as? APIError)?.code == "verification_code_expired" { self.video = nil }
                app.showError(error)
            }
            sending = false
        }
    }
}
