# Architecture

**Status:** approved. Built so far: steps 1 to 9 of the build order, except
paying on the website (step 8) and the production accounts (step 9). Items marked *(proposed)* have not been confirmed. Related:
[ENVIRONMENTS.md](ENVIRONMENTS.md), [IDENTITY.md](IDENTITY.md),
[ASTROLOGY.md](ASTROLOGY.md).

## What we decided

- Marriage-focused app, 18 and over, launching in Sri Lanka only.
- Go, one small server, no CI, low cost.
- Sign in with Apple and Google.
- Everyone needs a plan: first month free, then 100 LKR a month. 500 LKR a month
  adds AI features.
- Only verified people can send interest requests and match.
- A sends an interest request, B accepts, that is a match, then they can chat.
  Either side can unmatch or block.
- Posts are photos with audio at launch. Video comes later.
- Unverified users can post photos.
- Others see only a first name until two people match. The legal name from the ID
  document stays private.
- No comments at launch, so people can only talk after a match.
- Sinhala porondam (20 points) and Blind date video calls come after launch.
- Chat is kept until the account is deleted. No 30-day deletion.
- Verification and reports are reviewed by hand in a private admin page.
- A separate broker app comes later, on this same backend.

## Overview

```text
 iPhone app          Website                Admin (you only)
      \                 |                      /
       \                |                     /
        +---- Cloudflare (DNS, CDN) --------+
                        |
              VPS: Caddy -> one Go program
                  API + WebSocket chat
                  website + admin pages
                  background jobs
                 /          |          \
        Neon Postgres   Cloudflare R2   Outside services
                        (3 buckets)     Apple, Google, APNs,
                                        payment gateway, Sentry
```

One Go program does everything. Photos and audio never pass through it: phones
upload straight to R2 with short-lived links. The website is needed for payments,
impersonation reports and account deletion.

## Existing code: keep, change, remove

| Part | Decision *(proposed)* | Why |
| --- | --- | --- |
| Astrology engines | **Keep** | Self-contained and well tested |
| Matching engines and orchestrator | **Keep**, use profile IDs | Works; only the IDs change |
| Config, logging, Dockerfile, health check | **Keep** | Fits the new design |
| OpenAPI docs and docs-sync test | **Keep** | Stops the docs and code drifting apart |
| WebSocket hub | **Change** | Needs login and match checks |
| R2 uploads | **Change** | Needs private buckets and size limits |
| Database schema | **Rewrite** | Identity, matching and payments change it all. No real users, so start fresh |
| Migrations | **Change** to numbered files | One re-run script cannot safely change existing tables |
| `user_id` sent by the app | **Remove** | Today anyone can act as anyone |
| Batched chat saving | **Remove** | See Chat |
| 30-day chat deletion | **Remove** | Decided |
| pgvector feed | **Remove for now** | Nothing produces its 3-number vectors. Add back with real recommendations |

## Access rules

Checked on every request, in this order. The app's own checks are only for display.

1. **Signed in?** The session gives the account. The app never says who it is.
2. **Allowed to act for this profile?** From `profile_members`.
3. **Active plan?** Trial or paid.
4. **Verified?** For interest requests and matching.
5. **Allowed with this person?** Not blocked. Chat needs an active match.

| | No plan | Plan, unverified | Plan, verified |
| --- | --- | --- | --- |
| Pay, restore purchase, support, delete account | Yes | Yes | Yes |
| Set up a profile, submit verification | No | Yes | Yes |
| Browse, like photos | No | Yes | Yes |
| Post photos | No | Yes, marked as not verified | Yes |
| Send or accept interest, match, chat | No | No | Yes |

Verification is per person, plans are per account. When a plan ends, only
matches still see the profile. Matches, chats and verification are kept. Failed
payments get a few days of grace.

## Sign-in and sessions

1. The app sends Apple's or Google's token. The backend checks its signature,
   audience and expiry.
2. We look up `login_methods` by Apple's or Google's permanent user ID, never by
   email.
3. The backend returns a random session token. Only its hash is stored, so a
   session can be ended at once. It lasts 90 days after its last use.

A second login method is added from Settings while signed in. Deleting an account
also revokes Apple's token.

## Data

Identity tables are in [IDENTITY.md](IDENTITY.md). The rest *(proposed)*:

| Area | Tables |
| --- | --- |
| Sessions | `sessions`, `devices` (push tokens) |
| Verification | `verification_requests`, `verification_views` (who opened which file) |
| Profile | `profile_details`, `profile_photos`, `partner_preferences`, `settings` |
| Horoscope | `birth_details`, `charts` |
| Posts | `posts`, `post_media`, `likes` |
| Matching | `interests`, `matches`, `blocks` |
| Chat | `conversations`, `messages`, `read_markers` |
| Payments | `subscriptions`, `used_trials`, `payment_events` |
| Safety | `reports`, `disputes`, `admin_actions`, `banned_identifiers` |
| System | `uploads`, `jobs` |

Rules the database itself enforces:

- One approved document per person across the system
- One open interest request between two profiles
- One active match per pair
- Each payment event is processed once

## Matching

```text
interest:  pending -> accepted | declined | withdrawn
match:     active  -> ended (unmatch, block or ban)
```

- Accepting creates the match and its conversation in one step.
- Unmatching closes the chat for both. Messages are kept for abuse reports, until
  account deletion.
- At most 10 interest requests in 24 hours, without any text: people talk only after
  they match. After a no, the same person waits 30 days before asking again.
- Birth details are private. Others see results, not birth time or place, unless
  the owner's setting allows it.
- The date of birth is entered once, in the profile. It gives the age, drives the
  horoscope, and must match the ID document.

## Chat

- Messages are sent over HTTP. A WebSocket per device only delivers live updates, so
  sending works even when the live connection is down. The session is checked on
  connect and every minute.
- **Save first, then deliver.** A crash can never lose a confirmed message.
- Both people must be verified. If one loses it, the chat can only be read.
- At most 60 messages a minute.
- The app gives each message an ID, so a retry never creates a duplicate.
- Every message also sends a push, without its text. The open app hides it.
- Text and photos at launch. Voice later.

## Posts by unverified users

Anyone on a trial or plan can post, so impersonation has to be caught after the
fact *(proposed)*:

- Every post and profile shows clearly that the person is not verified.
- Lower limits in any 24 hours: 3 posts and 100 reactions, against 20 and 1000 for
  verified users.
- Reported posts from unverified users go to the top of the review queue. A
  credible impersonation report is acted on by hand: suspend the account while you
  check. Reports never hide anyone automatically, because that could be abused.

## Feed

Everyone's visible posts, newest first. The app shows everybody and marks who fits
your preferences. Showing people posts chosen for them can come later, once there is
enough activity to learn from.

One database function, `profile_visible`, decides who can see whom. Profiles, posts,
reactions and follows all use it.

## Files

| Bucket | Holds | Access |
| --- | --- | --- |
| `media` | Posts, profile photos, audio | Public through the CDN |
| `chat` | Chat photos | Private: short-lived links for the two people |
| `verification` | IDs and selfie videos | Private: reviewer only, logged, deleted after review |

Every upload has a type and size limit. Unused files are cleaned up automatically. The app removes location data before uploading. Public media can
be opened by anyone who has its exact link, even if the profile is hidden.

## Payments

```text
Apple In-App Purchase --+
                        +--> payment_events --> subscriptions --> plan, expires_at
Website gateway --------+
```

- The iPhone app sells through Apple only and does not mention other methods.
- The website sells the same plans through one gateway at first, PayHere or OnePay.
- The backend confirms every payment with the provider, never from the app.
- Before a purchase, check for an active plan from the other source, so nobody
  pays twice.
- Our backend runs the free month, with no card needed. One per person, checked by
  login, then by IC or passport on verification. For this, keyed hashes stay for a
  year after an account is deleted.
- Apple prices are in US dollars: about $0.29 and $1.49.

## AI (after launch)

- The app asks our backend, never the AI company directly.
- Each request checks the plan and a monthly limit, then records its cost.
- A total monthly spending limit switches AI off if reached.
- Ask permission before sending personal data to an AI company.
- Until this exists, sell only the 100 LKR plan and hide the assistant tab.

## Admin

Part of the same Go program, on its own port and address. Cloudflare Access does the
sign-in with your Google account, and the server checks Cloudflare's signed token
and your email again. Every action is recorded.

Built: the verification queue, photo review, newest posts with a hide button, account
search, suspensions and bans.
Reports are listed with the most harmful first. The account page shows the plan and payments.

## Background jobs

Stored in Postgres and run inside the Go program, so a restart loses nothing: push
notifications, plan expiry, file clean-up, account deletion and Apple purchase
updates.

## API conventions

- Base path `/v1`. "Me" comes from the session: `GET /v1/me`.
- Errors have a fixed code, so the app can show them in English, Sinhala or Tamil:
  `{"error": {"code": "verification_required", "message": "..."}}`
- Lists use cursors, not page numbers. Times are UTC.
- Limits on sign-in (60 a minute per address, because phones on one mobile network
  can share an address), likes, interest requests, messages and uploads.

## Hosting and backups

- One VPS (about 1 CPU, 1 GB) and Neon in the same region: Singapore or Mumbai.
- The Docker image is built on the Mac and copied to the server. No image registry.
- A deploy restarts the program, so chat drops for a few seconds and reconnects.
- Neon's own history, plus a nightly encrypted copy in a private bucket. Test a
  restore before launch.
- One server is a single point of failure. We accept this for the low cost. A
  second server would need a shared way to pass chat messages.

## App features not covered yet

The iOS design has these, but we have not discussed them:

| Feature | Suggestion |
| --- | --- |
| Blind date (3-minute video calls) | **After launch (decided).** Needs a video-call service, costs per minute, and live moderation |
| Comments | **Not at launch (decided).** They let unmatched strangers talk, which works around "chat only after a match" |
| Follows, reactions, sharing | Follows and reactions at launch; sharing later |
| Sound library, trending sounds | Users' own audio and properly licensed tracks only. Popular songs need licences |
| Group chat | Remove. It does not fit matching |
| Sinhala porondam (20 points) | **After launch (decided).** Hide it in the app until then. Today the backend has the Tamil 10-porutham systems, Western and numerology, but no Sinhala porondam |
| Daily forecast and good days | After launch |
| Driving licence as ID | Remove. We agreed on IC or passport |
| Phone, Facebook, Instagram sign-in | Remove from the app for launch |

## Build order

Each step ends with passing tests and updated API docs.

1. **Foundation (done):** environment renames, `lensdm_test`, numbered migrations, new
   schema, error format
2. **Accounts (done):** Apple and Google sign-in, sessions, deletion
3. **Profiles and files (done):** three buckets, profile, photos, birth details
4. **Verification and admin (done):** ID checks, photo review, suspensions and bans
5. **Posts, likes and feed (done):** photo posts with sound, five reactions, follows
6. **Interest, matches, blocks and reports (done):** also compatibility scores
7. **Chat and push notifications (done):** text, photos, hearts, read marks, typing
8. **Payments:** free month, plan checks and Apple (done), website pages to report a
   profile and delete an account (done), then the website gateway
9. **Production:** `local` environment, deploy command, backups, load test (done); then
   the server and the accounts, see `deploy/README.md`

The iOS app can replace its mock services one at a time from step 2.

After launch: AI features, Sinhala porondam (needs a rule set and worked examples
checked by an astrologer), Blind date, video posts, voice messages, broker app.

## Questions to settle

- Which payment gateway? Needs written quotes from PayHere and OnePay.
