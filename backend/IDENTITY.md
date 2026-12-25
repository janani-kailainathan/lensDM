# Identity, accounts and verification

How lensDM knows who someone is. Sign-in, sessions and account deletion are built;
verification is not yet. **Now** is for the
lensDM app; **Later** is for a separate broker app, which the backend must be
able to support without a rebuild. Items marked *(proposed)* are suggestions
that have not been confirmed.

## Decisions

- People may create more than one account. What we guarantee is that
  **only verified people can match**.
- An IC or passport proves who a person is. Phone, email, Apple and Google are
  only ways to log in.
- One account can have several login methods over time.
- Launch with **Sign in with Apple and Google only**. Phone codes may come later,
  because SMS costs money.
- A person can add an IC, a passport or both, and still counts as one person.
- Verification is reviewed by hand at first.
- Broker-added profiles will share the same pool and be visible in lensDM.

## Now

### Tables

```text
people           id, verified_at            a real human
identity_docs    person_id, type (ic/passport), country, number_hash, status
accounts         person_id                  a login
login_methods    account_id, type, value    unique (type, value)
profiles         person_id                  the matchmaking page
profile_members  account_id, profile_id, role   only "self" for now
```

- IDs are random and permanent. An IC number is never used as an ID: new users
  have not given one, documents get replaced, and the number is not secret.
- An approved document is unique by (type, country, number_hash).
- Every request checks `profile_members`. Never trust a profile ID just because
  the app sent it.

### What users can do

Everything below also needs an active plan or free trial. See
[ARCHITECTURE.md](ARCHITECTURE.md).

| | Unverified | Verified |
| --- | --- | --- |
| Browse, set up a profile | Yes | Yes |
| Like photos | Yes, with a daily limit *(proposed)* | Yes |
| Post photos | Yes | Yes |
| Send interest requests, match | No | Yes |
| Other features | Not decided | Not decided |

Profiles clearly show when someone is not verified *(proposed)*.

### Verification *(proposed steps)*

1. The user photographs their IC or passport inside the app.
2. They record a short selfie video saying a random code and turning their head.
3. The reviewer compares the video, the document photo and the profile photos.
4. Name and date of birth must match the document, and are locked once approved.
5. If unsure, the reviewer does a short video call.

Every new photo of a verified person is reviewed before others see it. Checking only
the main photo would let someone reorder an unreviewed one to the front.

### Document numbers

- Store a keyed hash (HMAC), with the key kept outside the database. A plain
  hash is not enough, because IC numbers are easy to guess.
- Sri Lankan NICs have an old format (9 digits plus V or X) and a new one
  (12 digits). Convert old to new before hashing.
- If someone uses a passport, also ask for their IC number when their country
  issues one. To check: whether Sri Lankan passports print the NIC number.
- A matching name and date of birth goes to manual review, never automatic
  rejection.
- If a document is already used, help the person recover the other account or
  open a dispute. Never merge automatically.

### Document photos and videos

- Keep them in a separate **private** bucket. The media bucket is publicly
  readable and must not be used.
- Only the reviewer has access, and every view is logged.
- Delete them soon after the decision. The exact period is not decided, and
  must allow for disputes.
- The privacy policy must explain what is kept and why.

### Impersonation *(proposed)*

| Case | Action |
| --- | --- |
| Someone's photos used by an unverified account | Report option in the app and on the website. Hide the profile during review of a credible report. |
| Someone else verified with their IC | The real owner opens a dispute. Suspend matching on the first account and recheck both. |
| Confirmed | Remove the account, free the document for its owner, block the impersonator's login and device. |

## Later: broker app

Not implemented. A broker can be a parent, relative or agent. They verify
themselves, then create profiles for other people.

- Add a `broker` role to `profile_members`, and `vouched_by` to `profiles`.
- Label these profiles "Added by [broker], a verified broker", kept separate from
  "Verified" *(proposed wording)*.
- The person can log in later, verify, and take over the profile with its matches
  kept. They choose whether the broker keeps access.
- One person added by several brokers stays one profile with several brokers.
- The person can have the profile removed quickly if they never agreed to it.
- Limit how many profiles a new broker can add. Banning a broker hides their
  unclaimed profiles.
- Record which account did each action on a profile.

## Open questions

- What else unverified users can and cannot do.
- Whether a broker can complete a match before the person verifies. Suggested: no.
