# Deploying

One small server runs three containers: the program, Caddy (HTTPS) and the nightly
backup. The database is at Neon and the files are in Cloudflare R2.

| Command (in `backend/`) | What it does |
| --- | --- |
| `make local` | Runs the production setup on this Mac and checks it, with a backup and a restore |
| `make load` | Measures how much `local` can take. Erases its data |
| `make deploy` | Tests, backs up, deploys this commit, and goes back if it does not work |
| `./deploy/deploy.sh rollback` | Goes back to the version before, with its settings |
| `./deploy/deploy.sh backup` | Makes a backup now |
| `./deploy/deploy.sh restore-test` | Loads the newest backup into a throwaway database on this Mac |
| `./deploy/deploy.sh logs` | Follows the program's log |

A deploy interrupts the app for a few seconds. Undoing one does not undo database
changes, so a migration must also work with the version before.

## Setting up production (once)

### 1. Server

A VPS with Ubuntu LTS, 1 CPU and 1 GB, in the same region as Neon.

1. Log in with an SSH key only; turn off passwords (`PasswordAuthentication no`).
2. Install Docker from docker.com (it needs Compose 2.30 or newer) and `rsync`. Let your user run `docker`.
3. Add 1 GB of swap, and turn on automatic security updates (`unattended-upgrades`).
4. In the provider's firewall, allow port 22, and port 443 only from
   [Cloudflare's addresses](https://www.cloudflare.com/ips/). Docker goes around `ufw`,
   so a firewall on the server itself is not enough.

### 2. Neon

Create a project with **Postgres 16**, the version used in the tests and backups. Use
the direct address, without `-pooler`.

### 3. Cloudflare

1. DNS: `api`, `admin` and the main domain point to the server, all proxied (orange cloud).
2. SSL/TLS: mode **Full (strict)**, and "Always Use HTTPS" on.
3. Create an Origin Certificate for the domain and `*.` the domain. Save it as
   `certs/origin.pem` and its key as `certs/origin.key`.
4. Turn on **Authenticated Origin Pulls**, and save Cloudflare's certificate for it as
   `certs/cloudflare-ca.pem`. Without it, Caddy refuses every connection.
5. R2: buckets `lensdm-media` (public, at `media.lensdm.com`), `lensdm-chat`,
   `lensdm-verification` and `lensdm-backup` (all private). Make **two** tokens: one for
   the first three, one for `lensdm-backup` only.
6. Zero Trust: an Access application for `admin.lensdm.com` that lets in only you.

### 4. Settings

```sh
cp -r deploy/production.example deploy/production
mkdir deploy/production/certs     # the three files from step 3
docker build -q -t lensdm-backup:keys deploy/backup
docker run --rm lensdm-backup:keys age-keygen > deploy/production/backup.key
```

Fill in every `CHANGE_ME`. The public key for `backup.env` is in `backup.key`.

`deploy/production/` is never committed. **Keep a copy of the whole folder in a password
manager.** Without `backup.key` no backup can be opened, and without the two keys in
`api.env` stored logins and ID hashes are useless. `backup.key` never goes to the server.

### 5. First deploy

`make deploy`, then `./deploy/deploy.sh restore-test`. Before real users arrive, also check
what `local` cannot: signing in, a purchase in Apple's sandbox, a notification, uploading
and seeing a photo, and a chat that stays open through Cloudflare for some minutes.

## Backups

- Every night at 02:00 Sri Lanka time, and before every deploy. Kept for 30 days.
- After 5 failed tries it waits for the next night. To hear about failures, put an address
  from a service such as healthchecks.io in `BACKUP_PING_URL`.
- They hold the database only. Photos and other files in R2 are **not** copied.
- Someone who deletes their account stays in the backups until those are 30 days old. The
  privacy policy must say so.
- Run `restore-test` once a month.

To really restore: create an empty Neon database, then use the command in `restore_test`
in `lib.sh` with that database as the target, change `DATABASE_URL` and deploy.

## How much it can take

Measured with `make load` on 25 December 2026: the program and Caddy sharing one CPU of
an Apple silicon Mac, 5,000 people, 20,000 posts and 125,000 messages.

| | Result |
| --- | --- |
| Requests per second | 800 without errors, 95% within 10 ms. 1,600 is too many: most fail |
| People with the app open at once | 3,000. Caddy then uses 360 of its 384 MB |

A small rented CPU is slower than this Mac's, and Neon is further away than a database
on the same machine, so expect less. When around 2,000 people have the app open at
once, move to a server with 2 GB and raise Caddy's `mem_limit` in `compose.yml`.
