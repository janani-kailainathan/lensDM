# Environments

Decisions for the lensDM backend. **Status** says what exists today; anything
marked "planned" is agreed but not built yet. The architecture is being
redesigned, so existing code and file names may change to fit this document.

| Env | Runs on | Purpose | Data | Status |
| --- | --- | --- | --- | --- |
| `dev` | Mac | Day-to-day development (`go run`) | Fake, safe to wipe | Works today, still named "local" in the code and README |
| `test` | Mac | Automated tests | Own `lensdm_test` database, reset on each run | Planned: tests currently share the development database |
| `local` | Mac | Production image and settings, run locally before a deploy | Fake, own database and bucket | Planned |
| `production` | Cloud | Real users | Real | Planned, shortly before launch |
| `staging` | Cloud | Production setup without real users | Fake | **Not now**, see below |

## Rules

- Same code everywhere. Only environment variables differ.
- Environments never share a database, bucket or secrets.
- No CI, now or later, to keep costs low. Tests and deploys run from the Mac.
- Never commit secrets. Only `.env.example` belongs in git.
- Tests that wipe data must refuse to run unless the database name ends in `_test`.

## Renames to make

- `docker-compose.local.yml` is the development stack today: rename it to
  `docker-compose.dev.yml`, so `docker-compose.local.yml` can be the
  production-like setup.
- Update the README and `.env.example` to say `dev`.

## `local`

The closest copy of production that can run on the Mac:

- the image built from `Dockerfile`, not `go run`, and without `-tags devdocs`
- limited to 1 CPU and 1 GB RAM, like the real server
- production settings, with Postgres + pgvector and MinIO in Docker
- the same Postgres major version as production

It cannot reproduce everything. These need checking on the real services:

- Neon: TLS, the connection pooler, and waking from auto-suspend
- Cloudflare R2: permissions, CORS and the public domain (MinIO stands in locally)
- domain, HTTPS certificates, real network delay
- CPU type, if the server is x86-64 and the Mac is Apple silicon

Before launch, `production` has no real users, so it can be used to check these,
then wiped.

## Deploying (planned)

One command, run from the Mac. It stops at the first failure:

1. Refuse if there are uncommitted changes.
2. Run all tests in `test`.
3. Start `local` and check that it is healthy.
4. Back up the production database.
5. Deploy, then check that production is healthy.
6. If that check fails, roll back to the previous version.

Rolling back code does not undo database changes. Migrations must also work with
the previous version: add columns first, remove old ones in a later deploy.

## `staging` (later)

Not implemented. Build it when there are **thousands of users**. Consider a
temporary one sooner if we start taking payments or have a risky migration.

- Same setup as production, on smaller machines
- Own database, bucket and secrets; fake data only, never a copy of real users' data
- One command to create it and load the fake data, so it can be deleted between uses
- Once it exists, production only accepts versions already deployed to staging
