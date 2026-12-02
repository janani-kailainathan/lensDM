# LensDM for iOS

Native SwiftUI app built from the Claude Design prototype
("lensdm mobile app"). It runs on mock data; the backend (`../backend`) is
not wired in yet.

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
│   ├── Palettes/              WarmHeritage.swift (the design), Monsoon.swift (example)
│   ├── Typography.swift       type scale; fonts in Resources/Fonts
│   ├── Metrics.swift          spacing, radii, control heights
│   ├── Icons.swift            all icons, mapped to SF Symbols
│   ├── Theme.swift            Theme + ThemeStore (saved choice of palette/appearance)
│   └── Components/            buttons, chips, segmented choice, avatar, match ring, toast…
├── Core/
│   ├── Models/     Post, Creator, MatchReport, MyProfile, Conversation…
│   ├── Services/   protocols the screens call (FeedService, MatchService, …)
│   └── Mock/       the prototype's sample data behind those protocols
├── Features/       Onboarding, Feed, Match, Discover, Profile, Create, Inbox, Assistant
└── Resources/      fonts (OFL), asset catalog
LensDMUITests/      UI tests that drive the feed gestures and main flows
```

## Changing the look

Screens never use hex values or font names directly; they read
`@Environment(\.theme)`.

- **Colours:** copy `DesignSystem/Palettes/WarmHeritage.swift`, change the
  values, add it to `PaletteSet.all` in `Palette.swift`. Pick it in the app
  under Me › ☰ › Colour palette. Each palette has a light set, a dark set, and
  `media` colours used over photos and video (the feed and camera stay dark).
- **Fonts:** the type scale follows `design_system.md` §3 (serif Display, Name and
  Verdict for brand moments; sans H1, H2,
  H3, Body Large, Body, Label/Meta, Badge) and lives in `Typography.swift`.
  Readable text is never below 16pt. Sinhala and Tamil characters fall back
  to Noto Sans Sinhala / Tamil automatically, and body text gets 1.75 line
  height when the app language is Sinhala or Tamil. To change a typeface,
  drop its .ttf files in `Resources/Fonts` (registered at launch) and change
  the names in `FontFace`.
- **Icons:** change the SF Symbol name in `Icons.swift`.

## Opening a screen directly

Debug builds accept `-ldScreen <name>` (Xcode: Product › Scheme › Edit Scheme ›
Arguments), like the prototype's "Jump to" buttons:

`welcome interests horoscope idcheck language feed comments match profile
discover activity remix share create duet post ask inbox chat me medetails
mehoroscope settings`

## Tests

```sh
xcodebuild test -project LensDM.xcodeproj -scheme LensDM \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

They check: swipe up/down, tap to pause, double-tap to like, hold the heart
for reactions, swipe left to a profile, photo carousel paging, the match
sheet, comments, follow → Following tab, chat with a reply, and onboarding
through to the feed.

## Not built yet

Placeholders show a toast saying so.

- Real video/photo playback (AVPlayer) and the camera (AVFoundation + filters);
  media and viewfinder are striped placeholders
- Network layer for the Go backend (`AppConfig.services` is `.mock`)
- Sign-in, ID upload, horoscope file picker
- Settings beyond appearance, profile editing for others, astrologer chat,
  new message, attachments, voice, sound search/trim, effects, gallery upload
- Localisation into Tamil and Sinhala (the language choice is stored only)
