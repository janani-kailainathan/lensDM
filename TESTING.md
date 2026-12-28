# Still to test

What has not been tested yet, and how to test it. Tick a line when it works, and
write what went wrong under it. Automated tests are described in `ios/README.md`
and `backend/README.md`.

Last updated: 28 December 2026.

## 1. Buying a plan (before launch, not tested at all)

The code is written, but no purchase has ever been made with it. Xcode's test
store fails on the iOS 26.5 simulator, which is a fault on Apple's side.

What is needed: another simulator version. One developer says iOS 26.2 seems to
work. It is a download of several GB:

    xcodebuild -downloadPlatform iOS -buildVersion 26.2

Then make an iPhone with that version in Xcode (Window > Devices and Simulators),
start the server with `make run` in `backend/`, and run `LensDMTests` on it.
They must pass, not be skipped. They cover:

- [ ] The price is shown
- [ ] A payment that fails changes nothing
- [ ] Buying starts the plan
- [ ] A renewal reaches the server
- [ ] Another LensDM account can't use the same purchase
- [ ] A purchase that a parent must approve starts after the approval

By hand, running the app from Xcode on that simulator:

- [ ] Settings > Plan > Subscribe, with Apple's payment sheet
- [ ] Cancel the payment sheet: nothing changes
- [ ] Manage subscription opens Apple's page
- [ ] Restore purchase, after deleting and installing the app again

## 2. The plan pages (works in the automated test; look at it yourself)

1. In `backend/`: `make run`, then sign in to the app.
2. In a second terminal: `make end-trial TO=<your username>`.
3. Leave the app and come back.

- [ ] The page "Keep using LensDM" replaces the app
- [ ] Sign out and Delete account work there
- [ ] The texts are clear

On the iOS 26.5 simulator this page says "The App Store can't be reached"
instead of the price.

## 3. Chat (works in the automated tests; try it yourself)

You must be verified and matched. `make people TO=<your username>` makes the
made-up people say hello; run it again and they answer.

- [ ] Text, photos, hearts, read marks
- [ ] Unmatch, report and block in the ⋯ menu

## 4. Settings (works in the automated tests; try it yourself)

- [ ] Sign up with a new test name: the username suggested from your first name (also
      for a name in Tamil or Sinhala letters), the city list, Groom / Bride, the birthday
- [ ] The names of towns, jobs and education in Tamil and Sinhala. The lists are in
      `ios/LensDM/Core/Models/Suggestion.swift`
- [ ] Horoscope › My chart › Non-believer: no scores anywhere, then take it back
- [ ] Match preferences: "Fits your preferences" appears on the right posts
- [ ] Settings: who can send me interests, activity status (in a chat, both ways), hidden
      words, quiet hours (needs real notifications), drafts, report history
- [ ] A post's ⋯ menu: save it, find it on Me, Not interested, then undo that on the profile
- [ ] Me › Likes: like a post, open it from there, take the like back
- [ ] Share a post and your profile to another phone, and open the links
- [ ] Inbox › Activity: a new reaction, and open the post
- [ ] Me › Interested in me, My interests and Matches: open each, accept, decline, open someone
- [ ] Record a sound for a post, on a real phone: is it loud and clear? Does the silent
      switch mute posts? Does your own music keep playing while you scroll?
- [ ] Discover (the magnifier on Home): filters, a #tag, a name
- [ ] Horoscope › Matches: the people who fit, best first
- [ ] The match score on a post: tap it for all your systems, and change them under
      Horoscope
- [ ] Download my data: save the file, open it, and read whether it is clear
- [ ] Read Help and Safety tips. The texts are mine: change what you don't like
- [ ] Nothing in the app says "not built yet"
- [ ] Multilingual (the default): are the right words in Tamil and Sinhala letters?
      The list is `ios/LensDM/Resources/Multilingual.xcstrings`
- [ ] Switch to Tamil and to Sinhala: read every page, and look for texts that are
      cut off, sound odd or are still in English. Try it with large text too
      (iPhone Settings › Accessibility › Display & Text Size)

## 5. On a real iPhone

How: "On your own iPhone" in `ios/README.md`. In short: `make phone` in `backend/`,
then Run in Xcode with your iPhone chosen. Use test pictures, never your real ID.

- [ ] Everything above
- [ ] Slow or lost mobile connection, while chatting and while posting
- [ ] Stop `make phone` and open the app: it opens at once with your own profile and
      horoscope; Home and Inbox say LensDM can't be reached. Start it again: both
      fill in by themselves within about 40 seconds. (Works in the automated test.)
      The app must have been opened once with the server running
- [ ] Recording the ID video with the real camera
- [ ] Scrolling a long feed for some minutes

## 6. Needs the Apple Developer membership

- [ ] Sign in with Apple
- [ ] Buying with a sandbox Apple Account, and in TestFlight
- [ ] Apple telling our server about renewals, failed payments and refunds
- [ ] Notifications on a real iPhone, sent by our server through Apple. First switch
      on the push entitlement (see `ios/README.md`). On the simulator, only
      simulated ones were tested: permission, banners, tapping
- [ ] The number on the app's icon goes up and down
- [ ] Notifications in Sinhala and Tamil

## 7. Needs the other accounts and the real server

- [ ] Sign in with Google
- [ ] Photos on Cloudflare R2, and the admin website behind Cloudflare Access
- [ ] The database on Neon
- [ ] Live chat through Cloudflare
- [ ] The first deployment

## 8. Before launch

- [ ] 10 to 20 people on TestFlight
- [ ] Someone who speaks Tamil and someone who speaks Sinhala well check all texts and
      star names. They were written by an AI. They are in
      `ios/LensDM/Resources/Localizable.xcstrings` and `Words.xcstrings`
- [ ] The website pages and the "Download my data" file are in English only: decide
      whether they need Tamil and Sinhala
- [ ] 15 to 20 real charts to check Vakya
