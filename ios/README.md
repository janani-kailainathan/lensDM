# LensDM for iOS

Native SwiftUI app built from the Claude Design prototype ("Tala App",
10 Dec 2026 redesign): SF Pro, Liquid Glass, SF Symbols.

The account is on the backend (`../backend`): sign-in, profile, photos,
settings, the birth chart and the ID check. So are posts and people: the feed
(newest first, pull down for new ones), reactions, profiles, photo
posts, reporting and blocking; and interest requests, matches,
compatibility and chat; and the free month and the paid plan.

The server marks who fits the match preferences (bride or groom, age, community);
the feed and profiles show the mark and hide nobody.

With a real account the app hides what the server doesn't have: video, a sound library,
comments, Blind date, the LDM tab, daily readings
(Horoscope has Matches and My chart) and the settings that would do nothing. All of that
is still there with sample data (`-ldMock YES`). Compatibility is shown system
by system, because the server gives no overall score; a post has room for one, so it
shows the first system the person chose. `FeedModel` asks for the scores of a whole
page of authors at once, and the server ranks the people on Matches (`BestFitsPage`). Discover is `LiveDiscoverView`.
Shared links (`SharedLink`) open through `lensdm://`, or the website's page.
`SoundRecorder` records the sound of a post, and `SoundPlayer` plays it for the screen on
top (`.playsSound`). `-ldSilence YES` records silence instead of using the microphone. The Inbox
of a real account is `RequestsView`: requests and chats.

`ChatModel` holds the chats. While the app is open it keeps one WebSocket, and
loads what it missed after every connect. A message has an ID from the start, so
sending it again never makes a second one. Messages that were not sent yet are
lost when the app is closed.

`PlanModel` sells one monthly plan through the App Store. The server decides
what is paid: the app only passes on what Apple signed, and finishes a payment
after the server has it. When the plan has ended, `PlanView` is the only page.

`Notifier` asks for permission after the first interest is sent, or from the Inbox
or Settings, tells the server this phone's address, and opens the right page when a
notification is tapped. A real iPhone needs the push entitlement, which only a
paid Apple Developer team can sign, so for now only the simulator has it
(`LensDM-Simulator.entitlements`). With the membership, use it for every device:
in the project's build settings, remove `[sdk=iphonesimulator*]` from
`CODE_SIGN_ENTITLEMENTS`. To try one on the simulator: `xcrun simctl push`.

The server has no Sinhala porondam yet (planned for after launch), so a real
account offers Vakya, Thirukanitham, Astrology and Numerology. Birth places are
searched with Apple Maps, which gives their position and time zone.

## Running it

1. In `backend/`: `make run`.
2. Run the **LensDM** scheme. On the welcome screen choose **Test sign-in** and
   type any name; the same name always opens the same account. Only debug builds
   have this button and only a `dev` server accepts it. Sign in with Apple and
   Google wait for their developer accounts.

### On your own iPhone

A free Apple account is enough; the app then works for 7 days, until you run it
from Xcode again.

1. Mac and iPhone on the same Wi-Fi, at home. Anyone on it can open every account
   on the test server, so don't use a public Wi-Fi, and never send your real ID.
2. In `backend/`: `make phone` instead of `make run`. It also writes
   `Local.xcconfig`, which tells the app the name of this Mac.
3. Connect the iPhone with a cable and tap Trust. Switch on Settings > Privacy &
   Security > Developer Mode on it; it restarts.
4. In Xcode, choose the iPhone at the top and press Run. The first time, the iPhone
   refuses to open the app: allow yourself in Settings > General > VPN & Device
   Management, and run it again.
5. The app asks to find devices on your network: allow it, then try again.

Later the app also opens without the cable, while `make phone` runs. If the Mac's
firewall is on, allow incoming connections when it asks. If the app can't reach the
server, open `http://<name of this Mac>.local:8080/healthz` in Safari on the iPhone:
no answer there means the Wi-Fi keeps devices apart, as guest networks do.

Sign in with Apple and notifications still need the paid membership.

## Without the server

Someone who has signed in can always open the app. `AccountCopy` keeps the server's
last answers about their own account (profile, horoscope, settings, preferences, ID
check status) in a file that iOS encrypts while the phone is locked, that is not in
backups, and that is deleted on signing out. The app opens from it at once and then
asks the server for the newest state.

Posts, interests and chats are not kept: Home and Inbox say that LensDM can't be
reached, with "Try again". They also load by themselves when the live connection is
back, which it tries at least every 40 seconds.

To see an ended free month: `make end-trial TO=<username>` in `backend/`, then
leave the app and come back. Run from Xcode, the app buys from the test store in
`LensDMTests/LensDM.storekit`; nothing is paid, and only a `dev` server accepts
it. Apple's simulator for iOS 26.5 has a fault that makes every test store fail
("The App Store can't be reached"). The `PurchaseTests` are skipped there.

Launch arguments for debug builds:

| Argument | Does |
| --- | --- |
| `-ldMock YES` | The whole prototype on sample data, without a server |
| `-ldScreen <name>` | The same, opening one screen (see below) |
| `-ldAPI http://192.168.1.10:8080` | Another server |
| `-ldSignedOut YES` | Forget the last session |
| `-ldLibrary YES` | Choose ID photos and the selfie video from the photo library, not the camera |

## Design rule: default iOS, in our red

Build with stock iOS components and behaviour, as Apple's own apps do. The
one difference: where iOS would use its default blue tint, we use our brand
red (`theme.colors.pri`). The design gives the content and the flow; iOS
gives the chrome.

- Sheets: the system sheet (Liquid Glass background, system detents and
  spacing), an inline navigation title and the system close button
  (`Button(role: .close)`). No custom backgrounds or hand-tuned margins.
- Navigation, toolbars, lists, forms, buttons, menus and pickers: the
  system ones, at their system sizes. Don't restyle them; set `.tint`.
- Spacing: the system's, including the space it keeps for the home
  indicator.
- Two exceptions where the default fails:
  - Glass buttons on a glass surface (such as a sheet) barely show. Use
    `.bordered`, tinted with the neutral `theme.colors.mut`.
  - Third-party sign-in buttons (Google, Facebook, Instagram) keep neutral
    text and their own logos, as those providers ask, not the tint.
    Sign in with Apple follows Apple's black/white rules.

The whole app follows this rule. The shared pieces are built on the
system's:
- `FormPage` / `GroupedSection` / `Form…Row` (`FormKit.swift`): a native
  `Form` with `Section`s, `Toggle`s, menu `Picker`s and compact
  `DatePicker`s. Outside a form (cards within a profile, the horoscope tab
  or the match sheet), `GroupedSection` draws the same look as a card.
- `.buttonStyle(.ld(…))`: `.glassProminent` (primary), `.bordered`
  (secondary), `.borderless` (link), at system control sizes.
- `pageHeader` / `tabTitle`: the system navigation bar, back button and
  large title, with toolbar buttons.
- Sheets: `.sheetThemed(theme)` at their root, so their glass and tint
  match the theme even over the dark feed.
- Choices between views or filters are segmented `Picker`s.

What stays custom is content, not chrome: the full-screen feed and its
side rail, blind date, the camera, chat bubbles and composers, chips for
picking several tags (interests, search tags), and cards inside a page.

Tabs: **Home** (Blind date / For You, search → Discover, + → Create; a
creator's profile is pushed), **Inbox** (All / Inbox / Interest /
Activity), **Horoscope** (Forecast, Matches, My chart) and **Me**
(profile, Edit Profile, Settings) sit together in the tab bar; **LDM**, the
assistant, sits on its own at the right (a search-role tab). A full
redesign of LDM is planned. The tab bar stays on pushed pages, except in a
chat, which hides it for its composer.

On a post, Share opens the system share sheet; ⋯ opens Remix, Save Video,
Add to Favourites, Not Interested and Report.

- iOS 26+, Swift 6, SwiftUI, no third-party dependencies
- Open `LensDM.xcodeproj` in Xcode 27 and run the **LensDM** scheme
- Folders are synced: a new `.swift` file under `LensDM/` is part of the app
  without touching the project file

## Layout

```text
LensDM/
├── App/            entry point, app state (AppModel), tab bar, debug jumps
├── DesignSystem/   ← every colour, font, size and icon lives here
│   ├── Palette.swift          colour roles (bg, card, pop, bd, fg, mut, pri, …)
│   ├── Palettes/              ModernHeritage.swift (the app's only palette)
│   ├── Typography.swift       type scale on the system font (SF Pro)
│   ├── Metrics.swift          spacing, radii, control heights
│   ├── Icons.swift            all icons, mapped to SF Symbols
│   ├── Theme.swift            Theme + ThemeStore (saved light / dark / automatic choice)
│   └── Components/            button styles, glass buttons, chips, grouped sections and native form rows (FormKit), avatar, toast…
├── Core/
│   ├── Models/     Post, Creator, MatchReport, MyProfile, Conversation…
│   ├── Services/   protocols the screens call (FeedService, MatchService, …)
│   ├── Network/    the backend: APIClient, Keychain, AccountCopy, LiveAccountService, LiveSocialService, photo preparation
│   └── Mock/       the prototype's sample data behind those protocols
├── Features/       Onboarding, Feed (incl. Blind date), Match, Discover, Horoscope,
│                   Profile (incl. Edit Profile, Settings), Create, Inbox, Assistant
└── Resources/      fonts (OFL), asset catalog
LensDMUITests/      UI tests that drive the feed gestures and main flows
```

## Changing the look

Screens never use hex values or font names directly; they read
`@Environment(\.theme)`.

- **Heart and ring:** a heart is a like, and only for a post. A wedding ring is an interest in a person
  (`Icon.interest`, our own symbol in Assets). A post shows both.
- **Colours (one palette):** "Modern Heritage" in
  `DesignSystem/Palettes/ModernHeritage.swift`: crimson-maroon and gold on
  warm ivory (light) or warm charcoal (dark). Each role in `Palette.swift`
  names its design token (`--brand-primary`, `--status-verified`, …).
  People choose only Light, Dark or Automatic (Me › Settings › Appearance).
  `media` holds the colours over photos and video (the feed and camera stay
  dark; the accent is the rose brand colour). Coloured items such as
  settings tiles use a `Tone` (brand, gold, verified, warning, danger,
  neutral) rather than a colour. Gold is never used for small text on light
  backgrounds (`goldForText` gives a readable amber), and the danger red is
  kept for errors only.
- **Fonts (fixed):** the system font (SF Pro) on the iOS type ramp, in
  `Typography.swift`. Fonts are deliberately not part of a palette. Sinhala
  and Tamil characters fall back to the bundled Noto Sans Sinhala / Tamil,
  and body text gets 1.75 line height when the app language is Sinhala or
  Tamil.
- **Icons:** change the SF Symbol name in `Icons.swift`.

## Languages

Multilingual, English, Tamil and Sinhala. Every new account starts with Multilingual,
whatever the phone's language is or the last account on it used. The choice at
sign-up or in Settings › Language changes everything at once and is saved with the
account.
iOS's own pages (photo picker, permission questions) follow at the next start.

- `Text("…")`, `Button("…")` and other SwiftUI texts translate by themselves.
  A plain `String` (a title passed to our own rows, a toast, an error) needs
  `tr("…")`. Dates: `date.text(…)`, not `date.formatted(…)`.
- Words that are saved or sent in English (community, bride or groom, star
  names) stay English in the data and are translated only when shown:
  `tr(word:)`.
- Multilingual is English with the traditional horoscope words in their own script:
  வாக்கியம், திருக்கணிதம், star names and so on in Tamil, පොරොන්දම් in Sinhala. They are in
  `Multilingual.xcstrings`; what isn't there shows in English. iOS and the date
  formats see it as English. A SwiftUI text with such a word needs `Text(tr("…"))`.
- Whole sentences, never pieces put together: the word order differs.
- The translations are in `LensDM/Resources`: `Localizable` (texts), `Words`
  (the fixed words) and `InfoPlist` (permission questions). Edit them in Xcode.
  Texts that only the sample data shows are marked as not to translate.
- After adding a text, build and run `scripts/check-languages.py <derived data>`:
  it lists every text without Tamil or Sinhala. `LanguageTests` also walks
  through all pages and fails on an English one.
- iOS names the months after the lunar months in Sinhala (දුරුතු for January).
  `date.text` writes ජනවාරි instead, and date pickers show English months.

## Opening a screen directly

Debug builds accept `-ldScreen <name>` (Xcode: Product › Scheme › Edit Scheme ›
Arguments), like the prototype's "Jump to" buttons:

`welcome signup language aboutyou horoscope idcheck interests feed comments
match profile discover blinddate blindcall activity remix share create duet
post ask inbox chat horotab me medetails mehoroscope settings people type`

## Tests

```sh
xcodebuild test -project LensDM.xcodeproj -scheme LensDM \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

They check: swipe up/down, tap to pause, double-tap to like, hold the heart
for reactions, swipe left to a profile, photo carousel paging, tapping the
handle to read the caption, the match button and compatibility sheet,
comments, a blind date call, accepting an interest, chat with a reply, LDM,
Discover's matches, the Interested in me list, the camera's text tool and
filters,
Looking for moving match scores, and phone sign-in through onboarding to the
feed.

`LiveAccountTests` runs against a real server: sign-up, restart, photo, profile,
settings and deletion, birth details, the ID check, the feed, posting,
reporting, blocking, requests, matches, compatibility, chat, notifications, the plan,
match preferences and the copy of one's data. It is
skipped unless `make run` is running in `backend/`.

`LensDMTests` runs inside the app: that signing out ends the live connection, the
username, birthday and town rules, and buying, renewing and restoring in Xcode's test
store, against the same server.

## Not built yet

Only sample data shows these. Placeholders show a toast saying so.

- Real video/photo playback (AVPlayer) and the camera (AVFoundation);
  media and viewfinder are striped placeholders. Camera filters and text are
  drawn as SwiftUI effects for now (`Create/CameraEffects.swift`)
- The backend for daily readings and LDM (see the top). The screens
  already call service protocols; `AppConfig.services()` chooses who answers.
  Phone sign-in exists only with sample data.
- Blind date video (calls are simulated: the camera and the other person are
  placeholders); picking who to call is mock data
- Settings rows marked "not built yet" (phone number, security, a second way to
  sign in, hidden words, drafts, saved posts, report history), and who can
  contact me, activity status, quiet hours
- Real sign-in (Apple, Google), uploading a written horoscope
- Astrologer chat, new chat, attachments, voice, sound search/trim, effects,
  gallery upload
- The sample-only screens above in Tamil and Sinhala
