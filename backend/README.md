# lensDM — Backend

Go backend for lensDM, a marriage matchmaking app. One small process, sized for
a **1 vCPU / 1 GB** server.

It is being rebuilt step by step. **Done:** the foundation, accounts (sign-in,
sessions, deletion), profiles and files, verification with its admin website,
posts with the feed, interest requests, matches, blocks, reports, chat,
push notifications, the free month, Apple payments, a website to report a profile
or delete an account, and the tools to deploy and back up. Paying on the website is next.

| Read | For |
| --- | --- |
| [ARCHITECTURE.md](ARCHITECTURE.md) | The design, launch scope and build order |
| [IDENTITY.md](IDENTITY.md) | Accounts, verification and impersonation |
| [ENVIRONMENTS.md](ENVIRONMENTS.md) | `dev`, `test`, `local`, `production`, `staging` |
| [ASTROLOGY.md](ASTROLOGY.md) | Charts and matching engines |

## Quick start

**Prerequisites:** Docker, Go **1.26+** and a C compiler (on macOS, the Xcode
command-line tools). The astronomy library is C.

```bash
cd backend
make run                        # start Postgres + MinIO, then the API
curl -s localhost:8080/healthz  # {"status":"ok"}
```

| Command | What it does |
| --- | --- |
| `make up` / `make down` | Start / stop Postgres and MinIO (data is kept) |
| `make people` | While `make run` is running: add 10 made-up people. `make people TO=<username>` also has two of them send you an interest, everyone you asked says yes, and your matches write or answer |
| `make end-trial TO=<username>` | End the free month of a person on the dev database, to try paying |
| `make phone` | Like `make run`, but also for your own iPhone on the same Wi-Fi. Home only: the test login opens every account. See `ios/README.md` |
| `make run` | Run the API on `dev`, the admin website at http://localhost:8081 and the public website at http://localhost:8082 |
| `make docs` | Same, with API docs at http://localhost:8080/docs |
| `make test` | Every test, on the separate `lensdm_test` database |
| `make db-reset` | Erase the `dev` database |
| `make local` | The production setup on this Mac, checked: [deploy/README.md](deploy/README.md) |
| `make load` | Measure how much `local` can take |
| `make deploy` | Put this commit on the server |

Settings come from `.env.example`. To change any on your Mac, put them in `.env`,
which git ignores.

## Layout

```text
backend/
├── cmd/api/                 # start-up, router, shutdown
├── cmd/loadtest/            # measures how much `local` can take
├── cmd/vakyafit/            # checks reference charts, suggests Vakya bija slopes
├── internal/
│   ├── admin/               # the private admin website
│   ├── adminlog/            # records what administrators do
│   ├── auth/                # Apple and Google sign-in, sessions, deletion, bans
│   ├── connections/         # interest requests, matches, blocks, reports
│   ├── chat/                # messages between two matched people
│   ├── live/                # WebSocket connections to open apps
│   ├── push/                # notifications through Apple
│   ├── config/              # settings from environment variables
│   ├── export/              # the copy of someone's data
│   ├── database/            # connection pool, migration runner
│   │   ├── migrations/      # numbered SQL files
│   │   └── dbtest/          # clean database for integration tests
│   ├── httpx/               # JSON and error helpers
│   ├── jobs/                # background work stored in Postgres
│   ├── secret/              # encryption and keyed hashes
│   ├── plans/               # free month, paid plans, Apple payments
│   ├── posts/               # posts, feed, reactions, follows
│   ├── profile/             # profile, photos, preferences, settings, horoscope
│   ├── storage/             # uploads to three R2 buckets, clean-up of unused files
│   ├── verification/        # ID checks and the reviewer's decisions
│   ├── website/             # the public website
│   ├── matching/            # matching engines and orchestrator 
│   ├── astrology/           # charts: Vakya, Thirukanitham, Western, numerology
│   └── docs/                # /docs page, only with -tags devdocs
├── deploy/                  # local, deploy, backups: see deploy/README.md
└── docs/openapi.yaml        # the API contract
```

The previous feed, chat and matching endpoints were removed because they had no
sign-in. They are in git history before this change, for reference.

## Database changes

Migrations are numbered SQL files in `internal/database/migrations/`. They run at
start-up, each one once, all together or not at all.

- Add a new file, such as `0002_add_follows.sql`. Never edit one that has been
  applied: the API refuses to start if you do.
- Until the first production deploy, editing `0001_initial.sql` is fine. Run
  `make db-reset` afterwards.
- Changes must also work with the previous version of the program, so a deploy can
  be rolled back: add first, remove in a later deploy.

## Sign-in

Nobody has a password. The app signs in with Apple or Google, then:

1. Make a random `nonce`. Give Apple or Google its SHA-256 in lowercase hex.
2. Send the identity token and the original `nonce` to `/v1/auth/apple` or
   `/v1/auth/google`. Apple also needs the `authorization_code`.
3. Keep the returned `token` in the Keychain and send it as
   `Authorization: Bearer <token>`. It lasts 90 days after its last use.

`GET /v1/me` returns the account, `POST /v1/me/login-methods/...` adds a second way
to sign in, and `DELETE /v1/me` erases the account. Deleting also withdraws our
Apple access through a background job, retried for about two days if Apple is down.
Look for `job failed` errors in the logs.

`GET /v1/me/export` gives people a copy of their data as one web page. It works for
suspended accounts and without a plan. A test fails when a new table is neither in
the copy nor left out for a written reason.

`make run` and `make docs` also accept a test login: `POST /v1/auth/dev` with
`{"name": "amaya"}`. The same name always gets the same account. It is compiled in only
with `-tags devlogin`, and such a program refuses to start in production.

To try real sign-ins on `dev`, put your own `GOOGLE_CLIENT_IDS` and `APPLE_*` values
in `.env`. Tests use a fake Apple and Google and need none of this.

## Uploading a file

Files go from the phone straight to storage:

1. `POST /v1/uploads` with the purpose, type and exact size.
2. `PUT` the file to the returned `url` with exactly the returned `headers`.
3. Use the upload `id`, for example in `POST /v1/me/photos`.

Each link works for five minutes and accepts one file of that type and size. The
server then checks that the contents really are that type. Uploads never used are
deleted after a day; removed photos, and files of deleted accounts, within about
an hour or two.

There are three buckets: `media` is public, `chat` and `verification` are private.
Before launch, check on real Cloudflare R2 that only `media` is public, and that a
link cannot replace an uploaded file (`If-None-Match`). MinIO passes both.

## Posts and the feed

A post has 1 to 10 photos (JPEG or WebP) and optional sound (AAC in an `.m4a` file,
under 3 MB). Upload the files first, then `POST /v1/posts`. The app must remove
location data from photos before uploading.

`GET /v1/feed` returns everyone's posts, newest first. Pass `next_cursor` back as
`?cursor=` for the next page. Always show when an author is not `verified`.
`fits` says whether the author fits the reader's partner preferences.

Who can see whom is one database function, `profile_visible`. Every feature that
shows people or their content must use it.

## Matching

`POST /v1/interests` asks someone to match. If they accept, the match and its
conversation are created together. Only verified people can ask or accept.

- At most 10 requests in 24 hours, and no text with them.
- After a decline or an unmatch, the person who was refused waits 30 days before
  asking again.
- The full name appears only while two people are matched.
- `GET /v1/profiles/{id}/compatibility` gives scores to anyone who sees the profile.
  Charts and details reveal the time of birth, so only matches see them, unless the
  owner allows all verified people.
- `GET /v1/compatibility?ids=…` gives the scores of up to 50 people at once, for lists.
- `GET /v1/best-fits?engine=…` ranks the people who fit my preferences by one system. It
  compares the newest 500 on every request; revisit that with thousands of people.

Reports appear on the admin website, with possible children first, then impersonation
by people who are not verified.

Every username ends with `.lens`, which the app shows as a fixed part of the field.
`GET /v1/usernames/free` suggests one that is free. Accounts from before this rule
keep theirs.

`GET /v1/discover`, `GET /v1/people` and `GET /v1/posts?q=…` are the Discover page. A
search covers usernames (with or without `.lens`), first names, captions and `#tags`, never last names. It reads
every row, which is fine for thousands of posts; add trigram indexes (`pg_trgm`) later.

`GET /v1/activity` lists new reactions, for the Inbox. They send no push notification.

`GET /v1/followers` and `GET /v1/following` list the people behind the numbers on my
profile. Everyone sees the numbers, but only their owner sees the names. **The app has no
Follow any more** (since 28 December 2026: an interest is the only way to connect), so it
uses neither these nor `/profiles/{id}/follow`. They stay in case Follow comes back.

A profile's `stats` have the number of interests received and sent, and of matches, for
everyone to see. Who they are stays private, and a declined interest still counts: a number
that drops would tell the sender.

`GET /v1/likes` lists the posts I reacted to, `GET /v1/saved` the ones I saved. Nobody
else can see those lists. `PUT /v1/profiles/{id}/mute` keeps someone's posts out of my
feed and popular posts; their profile, search and matching stay as they are.

Links shared from the app are `/u/<profile id>` and `/p/<post id>` on the website. The
page names nobody; its button opens the app with `lensdm://`. With a paid Apple
membership, add universal links, so that the app opens without the page: the Associated
Domains entitlement, and `/.well-known/apple-app-site-association` with the team ID.

## Chat and notifications

Messages are sent with `POST /v1/conversations/{id}/messages`. The app chooses a
`client_id` for each one, so sending it again after a lost connection never makes a
second message. Both people must be matched and verified.

Settings also decide who may send me an interest request (`contact_from`), whether
matches see when I was active (`show_activity`, which works both ways), which posts stay
out of my feed (`hidden_words`), and whether notifications are silent from 22:00 to 7:00
(`quiet_hours`, in `time_zone`).

`GET /v1/live` is a WebSocket for open apps: new messages, hearts, read marks, typing,
requests and matches. It keeps nothing. After every connect, the app loads its
conversations again to get what it missed. Signing out or a suspension closes the
connection within a minute.

Notifications are background jobs, sent for requests, accepted requests and messages.
They name the other person by first name and never contain the message. The server
always sends them, also when the app is open, because a phone can lose its connection
without us knowing; the open app decides whether to show them. The texts in English,
Sinhala and Tamil are in `internal/push/push.go`.

To send real ones, create a key with "Apple Push Notifications service" at
developer.apple.com and set `APNS_KEY_ID` and `APNS_PRIVATE_KEY` in `.env`. Apps installed
from Xcode register with `sandbox: true`.

## Plans and payments

Everyone starts with a free month. After that, everything except the account, plan and
device endpoints answers 402 `plan_required`. Without a plan, a person is visible only to
their matches, and nothing is deleted.

1. The app buys with StoreKit 2, with the account ID as `appAccountToken`.
2. It sends Apple's signed transaction to `POST /v1/me/plan/apple`.
3. Apple tells `POST /v1/webhooks/apple` about renewals, failed payments and refunds.

The server checks Apple's signature against the root certificate in
`internal/plans/apple_root_g3.pem`, so no app can invent a purchase, and no Apple key is
needed. News that is old or arrives twice changes nothing.

Test purchases (TestFlight and Apple's reviewers) work on production too, because Apple
reviews the app there. The admin website marks them. Purchases from
Xcode's test store cost nothing and anyone can make them, so only `dev` builds (`make run`)
accept them. `make end-trial TO=<username>` ends a free month on `dev`.

A login or ID document gets one free month. After an account is deleted, only a keyed
hash of each stays for a year, to check this. The privacy policy must say so.

In App Store Connect: create two monthly subscriptions in one group with product IDs
ending in `.basic.monthly` and `.plus.monthly`, switch on the billing grace period, leave
Family Sharing off, and set both notification addresses (version 2) to
`https://<our API>/v1/webhooks/apple`.

## Verification

1. `POST /v1/me/verification/code` gives four digits, valid for 30 minutes.
2. The person records a short video (MP4, H.264, under 20 MB): they turn their head
   and say the digits.
3. Upload the video and the document photos, then `POST /v1/me/verification`.
4. A reviewer decides on the admin website. `GET /v1/me/verification` has the result.

They need a profile with a photo first. ID photos and videos are erased 30 days
after the decision.

## Public website

For people without the app, on its own port, `WEBSITE_PORT`. No JavaScript is needed.

- `/report`: report a profile without an account. The email address is erased 30 days
  after the report is closed. The admin website shows that nobody checked the address.
- `/delete-account`: sign in with Apple or Google, confirm, and the account is erased.
  Signing in here never creates an account.
- `/privacy` and `/terms`: the app links to both. **When you change what is stored, who
  sees it or how long it stays, change `internal/website/pages/privacy.html` too.**

Signing in needs a public https address, so it cannot be tried on `dev` with the real
Apple and Google:

- **Apple:** create a Services ID, grouped with the app's ID so that people keep the same
  user ID, with the return address `<WEBSITE_URL>/delete-account/callback/apple`.
- **Google:** create an OAuth client of type "Web application" with the redirect address
  `<WEBSITE_URL>/delete-account/callback/google`.

## Admin website

It has its own port, `ADMIN_PORT`, and is never served by the public API. On `dev`
it needs no sign-in and only answers this Mac.

In production, Cloudflare Access handles the sign-in:

1. In Cloudflare Zero Trust, add a self-hosted application for the admin address,
   with Google as the login and a policy allowing only your email.
2. Set `CF_ACCESS_URL`, `CF_ACCESS_AUDIENCE` (the application's AUD tag) and
   `ADMIN_EMAILS`.

The server checks Cloudflare's signed token and the email again on every request.

## Errors

```json
{"error": {"code": "not_found", "message": "no such endpoint"}}
```

`code` never changes, so the app can translate it. `message` is for developers.

## API docs

`make docs` serves them. They are compiled in only with `-tags devdocs`, so
production never contains them. Scalar is vendored and nothing external is
contacted. `go test` fails if `docs/openapi.yaml` and the code disagree.

## Tests

`make test` runs everything. Tests that need a database erase it, so they refuse
any database whose name does not end in `_test`. Plain `go test ./...` also works
without Docker, but skips those tests.

| Area | Tests |
| --- | --- |
| Database (`database`) | Migrations from empty, repeated, started by several servers at once, edited, and after a rollback. The rules the database enforces: one person per document, one open interest per pair, one active match per pair, payment events once. Deleting a person removes their data. |
| API (`cmd/api`) | Error format, panics, health check, and docs matching the code |
| Sign-in (`auth`) | Forged, expired and wrong-app tokens, a wrong nonce, stolen Apple codes; first sign-ins at the same moment; sessions; adding a login; suspended and banned people; deletion with Apple down; rate limit |
| Background jobs (`jobs`), encryption (`secret`), settings (`config`) | One run per job with several servers, retries, tampering and wrong keys, stricter production settings |
| Files (`storage`) | Real uploads to MinIO: wrong size, disguised files, replacing a file, private buckets, limits, clean-up |
| Profiles (`profile`) | Validation, age limit by Sri Lankan date, locked details after verification, who can see what, photos, horoscope recalculation |
| Posts (`posts`) | Real photo and sound uploads, deletion of files, feed pages without gaps or repeats, who sees what, hidden posts, reactions, follows, who fits the preferences, daily limits under simultaneous requests |
| Copy of my data (`export`) | Everything of mine and nothing of others, suspended and unfinished accounts, no table forgotten |
| Matching and safety (`connections`) | Every request path, both people acting at the same moment, waiting times, limits, names and charts before and after a match, blocks, reports |
| Chat (`chat`, `live`, `push`) | Real WebSockets, retries and both people sending at the same moment, blocking during a send, read marks, private photos and their clean-up, notifications against a fake Apple server |
| Plans (`plans`) | A fake Apple that signs like the App Store: buying, renewing, failed payments, refunds, old and repeated news, forged and stolen purchases; Apple's real certificates |
| Public website (`website`) | Reports without an account, spam and limits; deleting with a fake Apple and Google; stolen, old and swapped sign-ins; forms sent by other websites |
| Verification and admin (`verification`, `admin`) | ID numbers old and new; the whole path from app to approval through the real pages; reviewer mistakes; a stolen IC and its real owner; bans; private files and their deletion; forged and wrong admin tokens |
| Astronomy (`astrology/sky`, `astrology/ephem`) | Meeus reference values: sidereal time, Lahiri ayanamsa, Moon and Venus positions to 1′. The Ascendant is checked to lie on the eastern horizon. Placidus is checked at the equator and its cusps for order; Porphyry is used near the poles. **Concurrency:** 32 goroutines produce results identical to serial calls. |
| Vakya (`astrology/vakya`) | Kali-epoch state; planetary apsides against Burgess's 499 CE table; ayanamsa; Chandravakyas 1, 2 and 248 against the traditional values; Mesha sankranti on 13 or 14 April for 1950–2040; agreement with modern Lahiri; overrides. Bija parsing and the size of its shifts. Reference-chart parsing. A synthetic round trip: charts generated with known bija verify cleanly, and the fitter recovers the slopes. `TestReferenceCharts` is **skipped** until real charts are added. |
| Vedic rules (`astrology/vedic`) | Table integrity, nakshatra/pada/navamsa boundaries, known porutham pairs. Rasi counts including conditional and ashtama, eka nakshatra pass/fail/half. Sevvai with every cancellation path and mutual cancellation, Rahu-Ketu dosha. Papa points worked by hand, the balance window, and `RuleConfig` validation. |
| Birth time (`astrology`) | Sri Lanka 1996 skipped hour and the 1996 and 2006 repeated half-hours (with and without `utc_offset`), India 1943 `+06:30` and 1900 Madras time, Local Mean Time. Full chart computation; 24 goroutines computing charts concurrently. |
| Numerology, Western | Hand-checked Pythagorean and Chaldean values including master numbers; synastry aspects, orbs and symmetry. |
| Matching (`matching`) | All four engines table-driven, registry, orchestrator (chosen engines, dealbreakers, failing or panicking engines isolated), 400 concurrent requests, evaluation under 1 ms |

## Settings

| Variable | Default | Notes |
| --- | --- | --- |
| `DATABASE_URL` | **required** | |
| `APP_ENV` | `production` | `dev` relaxes the checks marked * |
| `ENCRYPTION_KEY`, `IDENTIFIER_HASH_KEY` | **required** | 32 bytes in base64. Back them up: without them, stored tokens and ID hashes are useless. *Production refuses the example keys |
| `APPLE_CLIENT_IDS`, `GOOGLE_CLIENT_IDS` | required* | Comma-separated bundle IDs and OAuth client IDs |
| `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` | required* | The key is the `.p8` file in base64 |
| `CLIENT_IP_HEADER` | required* | `CF-Connecting-IP` behind Cloudflare. The server must then accept traffic only through Cloudflare |
| `PORT` | `8080` | |
| `LISTEN_HOST` | every address | `127.0.0.1` in `dev`, so that only this Mac is answered |
| `DB_MAX_CONNS` | `8` | Keeps 0 idle connections |
| `R2_ACCOUNT_ID` / `R2_ENDPOINT` | one required | The endpoint overrides the account-derived R2 URL |
| `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_PUBLIC_BASE_URL` | **required** | The public URL is the media bucket's |
| `R2_MEDIA_BUCKET`, `R2_CHAT_BUCKET`, `R2_VERIFICATION_BUCKET` | **required** | Three different buckets |
| `R2_REGION` | `auto` | `us-east-1` for MinIO |
| `R2_USE_PATH_STYLE` | `false` | `true` for MinIO |
| `UPLOAD_URL_TTL` | `5m` | Also how long a reviewer's link to an ID file works |
| `APNS_KEY_ID`, `APNS_PRIVATE_KEY` | empty | Push notifications. The `.p8` file in base64. Required in production |
| `WEBSITE_PORT`, `WEBSITE_URL` | off | The public website and its address |
| `APPLE_WEB_CLIENT_ID`, `GOOGLE_WEB_CLIENT_ID` | required* with `WEBSITE_PORT` | Signing in on the public website |
| `LEGAL_NAME`, `LEGAL_ADDRESS`, `CONTACT_EMAIL`, `DATA_LOCATION`, `LEGAL_DATE` | required* with `WEBSITE_PORT` | The privacy policy and the terms |
| `ADMIN_PORT` | off | The admin website |
| `ADMIN_EMAILS`, `CF_ACCESS_URL`, `CF_ACCESS_AUDIENCE` | required* with `ADMIN_PORT` | Who may enter, and the Cloudflare Access application |
| `SHUTDOWN_TIMEOUT` | `15s` | |
| `LOG_LEVEL` | `info` | JSON logs to stdout |

**Testing from a phone on the same Wi-Fi:** upload links contain the `R2_ENDPOINT`
host, so set `R2_ENDPOINT` and `R2_PUBLIC_BASE_URL` in `.env` to your Mac's address,
such as `http://192.168.1.20:9000`.

## Matching engines

| Engine | Computation | Score |
| --- | --- | --- |
| `VEDIC_VAKYA` | Surya Siddhanta mean motions by Ahargana, Manda/Sighra corrections, bija drift, Chandravakya Moon (248-day khanda), SS ayanamsa for Lagna | 10 poruthams, out of 10 |
| `VEDIC_THIRUKANITHAM` | Astronomy Engine positions, Lahiri ayanamsa, mean node | 10 poruthams, out of 10 |
| `WESTERN_SYNASTRY` | Tropical, Placidus; aspects between Sun, Moon, Mercury, Venus and Mars | 0–100 |
| `NUMEROLOGY` | Life Path, Birth, Destiny, Soul Urge (Pythagorean or Chaldean) | 0–100 |

To add an engine, implement `matching.Matcher` and register it in
`DefaultRegistry`. Vedic engines need one female and one male profile; other pairs
get `UNSUPPORTED`.

#### Vedic rules

`vedic.RuleConfig` holds every regional convention: Rasi counts, Eka
Nakshatra grades, Papa Samyam houses, weights and balance, Sevvai houses and
cancellations, and Rahu-Ketu houses. `vedic.DefaultRules()` is the Tamil /
Sri Lankan set (`TAMIL_SRI_LANKA_2`):

| Rule | Default |
| --- | --- |
| Rasi (count bride → groom) | 7, 9, 10, 11, 12 pass. 2–6 earn ½ if Rasi Adhipathi is not an enemy pairing (same lord, friends or neutral). 8 (ashtama) fails. |
| Same rasi (count 1) | Groom's star ahead of the bride's: 1. Behind: ½. Same star: the eka nakshatra grade. |
| Eka nakshatra (grades DINA) | Rohini, Thiruvathirai, Magam, Hastham, Visakam, Thiruvonam, Uthirattathi, Revathi pass. Bharani, Ayilyam, Swathi, Kettai, Moolam, Avittam, Sathayam fail. Others earn ½. |
| Rajju exception | Same star on the pass list with different padas: Rajju is exempt (`PASS_EKA_NAKSHATRA_EXCEPTION`). Same pada: `CONSULT_ASTROLOGER`, which becomes the verdict unless something else fails. |
| Papa Samyam | Mars 1, Rahu/Ketu/Saturn ¾, Sun ½ in houses 1, 2, 4, 7, 8, 12 from Lagna ×1, Moon ×½, Venus ×½. Balanced if 0 ≤ groom − bride ≤ 1.5, or within ±1.0. |
| Sevvai | Mars in 2, 4, 7, 8, 12 from Lagna, Moon or Venus. Cancelled by Mars in Mesha, Vrischika or Makara, by the house-sign exceptions, or by Jupiter conjunct or aspecting Mars (5th, 7th, 9th). If both partners have it, it cancels for the match (`sevvai_compatible`). A one-sided active Sevvai dosha fails the `require_sevvai_compatible` dealbreaker (default **on**) and makes the verdict NOT_RECOMMENDED. |

The rules travel in `MatchOptions.VedicRules`, so a regional ruleset can later be chosen per user without
changing engine code.

#### Calibrating Vakya (bija)

`vakya_bija.csv` holds drift slopes in arcminutes per century since the Kali
epoch, for Jupiter, Saturn, Rahu (Ketu follows), Mercury and Venus. They are
added to the raw Surya Siddhanta longitudes. All slopes are **0** until they
are calibrated against real charts:

1. Add 15–20 charts to `internal/astrology/vakya/testdata/vakya_reference.csv`,
   one row per chart. The format is in the file header. Give planets as rasi
   plus degrees (`Simha@12:30`) where the chart shows degrees; only those are
   used for fitting.
2. Run `go run ./cmd/vakyafit`. It lists every mismatch with the current engine
   and prints suggested `vakya_bija.csv` rows.
3. Paste the rows you accept, then run `go test ./internal/astrology/vakya`.
   `TestReferenceCharts` checks every chart and fails on real mismatches. A
   rasi/nakshatra difference within the row's tolerance of a boundary is
   logged instead.

### Cross-check against Swiss Ephemeris

Swiss Ephemeris is not a dependency because of its AGPL licence. It was used
once, locally, as a reference: pyswisseph 2.10.03 in Moshier mode, against
600 births from 1900 to 2050 at 12 locations from 1.4°S to 69.6°N. Results:

| Quantity | Mean / max difference |
| --- | --- |
| Lahiri ayanamsa | 0.12″ / 0.29″ |
| Sidereal grahas (Thirukanitham), tropical Sun–Pluto | 0.5–9″ / up to 19″ |
| Mean node (Rahu/Ketu) | 0.13″ / 0.19″ |
| Lagna, Ascendant, MC, Placidus cusps | under 0.2″ / 2.2″ |
| Rasi / nakshatra / sign / house changes | none |
| Pada / navamsa changes | 1 of 6000 (a point 1″ past a pada boundary) |

The check found a bug, now fixed: above the polar circles the Ascendant
formula could return the western (setting) point.
`sky.TestAscendantIsOnEasternHorizon` now covers latitudes up to ±80°.

**Vakya is not calibrated yet.** Bija slopes are 0 and
`testdata/vakya_reference.csv` is empty. Raw Surya Siddhanta Jupiter, Saturn and
Rahu differ from a modern sky by 4–6° on average.
