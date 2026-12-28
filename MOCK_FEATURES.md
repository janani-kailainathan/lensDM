# What the mock app had and the real app doesn't

The app began as a mock with the full UI and sample data. Real accounts don't show
the parts below. Nothing is deleted: every mock screen is still in `ios/LensDM` and
opens with sample data (`-ldMock YES`, see `ios/README.md`).

Tick a line when real accounts have it.

Last updated: 27 December 2026.

## 1. Could come back now

The server already has what these need, or needs a modest addition.

Suggested first:

- [x] **Match score on each post.** Mock: an "82%" button, tap for details. Now: the
      score of your first chosen system, such as "7/10"; tap for all systems
- [x] **Matches page in Horoscope.** Mock: people who fit you, best first. Now: the same,
      ranked by your first chosen system
- [x] **Discover.** Mock: people with age, city and community filters, and tag search.
      Now: the same, with new people first, and a search for people and posts

Suggested next, because it was planned for launch:

- [x] **Sound on photo posts.** Mock: the sound's name and a spinning disc. Now: record
      up to 1 minute of your own; it plays in the feed, with a button to turn it off.
      Music files can't be added, because popular songs need licences

Then:

- [x] **Activity in the Inbox.** Mock: new followers and likes, "Follow back". Now:
      likes only, on a page of its own, without notifications
- [x] **Sharing.** Mock: share a post or a profile link. Now: the same. The link's page
      on the website names nobody; it only opens the app
- [x] **Liked posts.** Mock: a tab on your profile. Now: the same; only you see it
- [x] **Followers and Following.** Mock: lists behind the numbers on a profile. Now:
      removed, because an interest is the only way to connect. A profile shows Interested
      in me, My interests and Matches instead. Other people see only the numbers
- [x] **Post menu.** Mock: save, favourites, not interested. Now: Save post, with a private
      list on Me, and Not interested, which keeps that person's posts out of the feed.
      Saving other people's photos to the phone is left out on purpose
- [x] **Settings.** Mock: who can contact me, activity status, hidden words, quiet
      hours, drafts, report history. Now: the same. Hidden words work on captions, quiet
      hours are 10 pm to 7 am, and drafts stay on the phone

The mock showed one overall match score. The server gives one score per system (Vakya,
Thirukanitham, Astrology, Numerology), because they can't be compared. Posts, the
Matches page and Discover show the first one chosen under Horoscope › Preferred horoscope.

## 2. After launch (decided)

- [ ] Blind date video calls
- [ ] Video posts, with the video camera, filters, text, duet and remix
- [ ] Sinhala porondam
- [ ] LDM, the AI assistant tab
- [ ] Daily, weekly and monthly forecast, nakath and good days
- [ ] Voice messages

## 3. Left out for a reason

- **Comments:** not at launch, because strangers could talk without matching
- **Popular songs:** they need music licences
- **Phone, Facebook and Instagram sign-in:** Apple and Google only at launch

## 4. Only a button in the mock

Tapping these did nothing real, or said "not built yet":

- Voice calls
- Astrologer chat
- Starting a new chat
- Gallery upload (photo posts can now use the photo library)
- Sound search and trimming
