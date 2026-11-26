# mydm — Backend

Go backend for a short-form media feed with real-time 1:1 chat. It is a single
process sized for a **1 vCPU / 1 GB** server: about **17 MB RSS at idle**, with
no Redis or message broker.

| Concern | How it is handled |
| --- | --- |
| Media | Never touches this server. Clients get a 5-minute presigned R2 `PUT` URL and upload directly. |
| Feed | pgvector cosine distance (`<=>`) over an HNSW index. Users without a taste vector get a trending list cached in RAM for 30 s. |
| Chat delivery | In-memory hub (`map[userID]*Client` + `sync.RWMutex`). Hand-off to the recipient's socket is non-blocking (~0.3 ms measured). |
| Chat storage | Every message goes on a buffered `chan`. A worker pool bulk-inserts batches of 50, or every 2 s. |
| Retention | A goroutine deletes chat messages older than 30 days at start-up and every 24 h. |

```text
backend/
├── cmd/api/main.go               # wiring, HTTP server, graceful shutdown, retention ticker
├── internal/
│   ├── config/config.go          # env loader + validation
│   ├── database/
│   │   ├── postgres.go           # pgxpool (memory-tuned) + migration runner
│   │   └── migrations.sql        # schema: users, posts, user_preferences, chat_rooms, chat_messages
│   ├── storage/r2.go             # presigned PUT URLs, HEAD checks, POST /upload-url handler
│   ├── feed/
│   │   ├── handler.go            # /feed, /posts, /users, /users/{id}/preferences
│   │   └── service.go            # pgvector queries, trending cache (go-cache + singleflight)
│   ├── chat/
│   │   ├── hub.go                # connection registry, routing, message types
│   │   ├── client.go             # WebSocket read/write pumps, per-socket rate limit
│   │   ├── worker.go             # batching persistence worker pool
│   │   ├── store.go              # Postgres bulk insert + cursor-paginated history
│   │   └── handler.go            # /chat/ws upgrade + /chat/history
│   ├── docs/                     # dev-only /docs + /ws-docs (build tag: devdocs)
│   └── httpx/httpx.go            # shared JSON helpers
├── docs/                         # openapi.yaml + asyncapi.yaml (the API contract)
├── docker-compose.local.yml      # Postgres 16 + pgvector, MinIO (R2 stand-in)
├── .env.example
└── go.mod
```

---

## Quick start

**Prerequisites:** Docker and Go **1.26+** (`brew install go`). Current releases of
`golang.org/x/sync` and `golang.org/x/time` require Go 1.26.

```bash
cd backend

# 1. Start Postgres (pgvector) + MinIO, and create the public "mydm-media" bucket
docker compose -f docker-compose.local.yml up -d
docker compose -f docker-compose.local.yml ps          # postgres healthy, minio-init exited (0)

# 2. Load local settings and run the API (migrations apply automatically on boot)
set -a; source .env.example; set +a
go run ./cmd/api

# 3. Check it
curl -s localhost:8080/healthz
```

The MinIO console is at http://localhost:9001 (user `mydmdev`, password `mydmdevsecret`).

> **Testing from a phone on your LAN:** presigned URLs embed the `R2_ENDPOINT`
> host, so set `R2_ENDPOINT` and `R2_PUBLIC_BASE_URL` to your machine's LAN IP
> (e.g. `http://192.168.1.20:9000`) instead of `localhost`.

To stop: `docker compose -f docker-compose.local.yml down` (add `-v` to wipe data).

### Production build

```bash
CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o bin/api ./cmd/api   # ~13 MB static binary
GOMEMLIMIT=256MiB ./bin/api
```

For real Cloudflare R2, unset `R2_ENDPOINT`, `R2_REGION` and `R2_USE_PATH_STYLE`.
Then set `R2_ACCOUNT_ID`, the R2 API token keys, `R2_BUCKET`, and
`R2_PUBLIC_BASE_URL` (your bucket's public `r2.dev` URL or custom CDN domain).

## Local API docs (development only)

Interactive docs are built into the server, but **only in dev builds**:

```bash
set -a; source .env.example; set +a
go run -tags devdocs ./cmd/api
```

| URL | What |
| --- | --- |
| http://localhost:8080/docs | Scalar reference for every REST endpoint, with "try it" requests and Swift (`NSURLSession`) snippets by default. |
| http://localhost:8080/ws-docs | WebSocket playground. **Create two test users** fills in clients A and B; connect both, send frames, watch `message` / `ack` / `error` events with latency, load history, or send raw/invalid frames. |
| `/openapi.yaml`, `/asyncapi.yaml` | The raw specs (`docs/`). `/asyncapi.json` is the same AsyncAPI document as JSON. |

- **Never in production.** Without `-tags devdocs` none of these routes exist and nothing is
  embedded. The release binary contains no Scalar bundle or specs; this was checked by building both.
- **No CDN, no external calls.** Scalar is vendored (`internal/docs/assets/scalar/`, see
  `VENDOR.md`). Its telemetry, web fonts, AI agent, MCP and request proxy are switched off, and a
  Content-Security-Policy blocks every non-local host.
- **The docs always match the code.** `cmd/api/docs_sync_test.go` (part of `go test ./...`)
  fails if a route is served but undocumented, or documented but not served. It also fails if a
  spec schema's fields differ from the Go struct's JSON fields, or if a `$ref` is broken. When you
  change an endpoint, update `docs/openapi.yaml` or `docs/asyncapi.yaml` in the same change.

---

## Tests

```bash
# Unit tests (no services needed)
go test -race ./...

# Unit and integration tests against the local stack
docker compose -f docker-compose.local.yml up -d
TEST_DATABASE_URL='postgres://mydm:mydm@localhost:5432/mydm?sslmode=disable' \
R2_TEST_ENDPOINT='http://localhost:9000' \
go test -race -count=1 -v ./...
```

| Area | Tests |
| --- | --- |
| R2 presigner (`storage/r2_test.go`) | URL shape for path-style and virtual-hosted (R2) endpoints, 300 s expiry, signed `content-type`, no checksum params, key format/validation, handler errors. **Integration:** real presigned PUT to MinIO, then `HEAD`. |
| Hub delivery (`chat/hub_test.go`) | Delivery to an online user in under 5 ms, offline users still persisted, backpressure, media URLs, last-login-wins replacement, slow-consumer eviction, shutdown. **End-to-end:** two real WebSocket clients, ack/error frames, 404 for unknown users, close code 1001 on shutdown. |
| Batch worker (`chat/worker_test.go`) | Flush at 50 messages, flush on interval, drain on close, retry with back-off, drop after max attempts, `Enqueue` never blocks. **Integration:** real bulk insert, unknown-user and duplicate rows skipped without failing the batch, 3-page cursor pagination. |
| Feed (`feed/service_test.go`) | Vector formatting and validation. **Integration:** cosine ordering, trending fallback, error mapping. |
| Docs sync (`cmd/api/docs_sync_test.go`) | Every served route is in `openapi.yaml` and vice versa; spec schema fields equal Go JSON fields for all request/response/WebSocket types; all `$ref`s resolve. |

Integration tests skip when their environment variable is unset.

---

## API

All JSON. Base path `/api/v1`. Errors are `{"error": "..."}`.

### Users and preferences

These two endpoints were added so the feed can be exercised. The spec lists no user endpoints.

```bash
curl -s -XPOST localhost:8080/api/v1/users -H 'Content-Type: application/json' \
  -d '{"username":"alice","display_name":"Alice"}'
# → 201 {"id":"<uuid>","username":"alice",...}

curl -s -XPUT localhost:8080/api/v1/users/<uuid>/preferences -H 'Content-Type: application/json' \
  -d '{"preference_embedding":[0.9,0.1,0.0]}'
# → 204
```

### `POST /upload-url`

```bash
curl -s -XPOST localhost:8080/api/v1/upload-url -H 'Content-Type: application/json' \
  -d '{"file_type":"image/webp","purpose":"post"}'
```
```json
{
  "upload_url": "http://localhost:9000/mydm-media/post/2026/11/25/01a2…webp?X-Amz-Algorithm=…",
  "method": "PUT",
  "headers": {"Content-Type": "image/webp"},
  "object_key": "post/2026/11/25/01a2….webp",
  "public_url": "http://localhost:9000/mydm-media/post/2026/11/25/01a2….webp",
  "expires_at": "2026-11-25T00:43:45Z"
}
```
`file_type` is `image/webp` or `audio/aac`, and `purpose` is `post` or `chat`.
The client must `PUT` the bytes with exactly the returned `Content-Type`,
because it is part of the signature. A mismatch gets a 403.

### `POST /posts`

Call this after the upload finishes. The server checks that each key was
minted by `/upload-url` and that the object exists (`HEAD`). If the object is
missing, it returns 422.

```bash
curl -s -XPOST localhost:8080/api/v1/posts -H 'Content-Type: application/json' -d '{
  "user_id": "<uuid>", "caption": "sunset",
  "image_r2_key": "post/2026/11/25/….webp",
  "audio_r2_key": null,
  "content_embedding": [1, 0.2, 0]
}'
```

### `GET /feed?user_id=<uuid>&limit=20&offset=0`

Returns `{"source": "personalized" | "trending", "posts": [...]}`.
`limit` ≤ 50 and `offset + limit` ≤ 100, which matches `hnsw.ef_search`.
Personalized posts include a `distance` (cosine, lower is closer).

### `GET /chat/ws?user_id=<uuid>` (WebSocket)

Client → server:
```json
{"type":"text",  "to":"<recipient uuid>", "body":"hey!", "client_id":"local-123"}
{"type":"image", "to":"<recipient uuid>", "media_key":"chat/2026/11/25/….webp", "client_id":"local-124"}
```
Server → client:
```json
{"event":"message", "message":{"id":"…","room_id":"…","sender_id":"…","recipient_id":"…","type":"text","body":"hey!","created_at":"…"}}
{"event":"ack", "client_id":"local-123", "delivered":true, "message":{…}}
{"event":"error", "client_id":"local-124", "error":"rate limit exceeded"}
```
- Each user has one live socket. A new login closes the old socket with code 1001.
- Limits: 10 messages/s (burst 20) per socket, 4000-character bodies, 16 KB frames.
- The server pings every 54 s. Clients must answer pongs (browsers and standard libraries do this automatically).
- `room_id` is deterministic: UUIDv5 with namespace `6f1f5c1e-8f0a-4c5b-9a57-3c1d2e4b7a90` over `"<smaller uuid>:<larger uuid>"`. Clients can compute it to load history before any message arrives.

### `GET /chat/history?room_id=<uuid>&cursor=<token>`

Returns up to 20 messages, newest first, plus `next_cursor`. Pass it back as
`cursor` to page older; `null` means the start of the conversation. The cursor
encodes `(created_at, id)`, so messages with the same timestamp are never
skipped.

> Messages reach Postgres up to 2 s after they are sent. Clients should merge
> live socket messages with history by `id`.

### `GET /healthz`

Returns DB status, online users, and persistence counters (`queued`, `persisted`, `skipped`, `dropped`, `rejected`).

---

## Configuration

| Variable | Default | Notes |
| --- | --- | --- |
| `DATABASE_URL` | **required** | |
| `PORT` | `8080` | |
| `DB_MAX_CONNS` | `8` | Pool keeps 0 idle connections. |
| `R2_ACCOUNT_ID` / `R2_ENDPOINT` | one required | The endpoint overrides the account-derived R2 URL. |
| `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET`, `R2_PUBLIC_BASE_URL` | **required** | |
| `R2_REGION` | `auto` | Use `us-east-1` for MinIO. |
| `R2_USE_PATH_STYLE` | `false` | `true` for MinIO. |
| `UPLOAD_URL_TTL` | `5m` | |
| `FEED_CACHE_TTL` | `30s` | Trending cache lifetime. |
| `CHAT_BATCH_SIZE` / `CHAT_FLUSH_INTERVAL` | `50` / `2s` | |
| `CHAT_WORKERS` / `CHAT_QUEUE_SIZE` | `2` / `8192` | When the queue is full, sends are rejected with an error frame instead of blocking. |
| `ALLOWED_ORIGINS` | empty | Browser origins allowed on the WebSocket. `*` allows all. |
| `SHUTDOWN_TIMEOUT` | `15s` | |
| `LOG_LEVEL` | `info` | JSON logs to stdout. |

---

## Design notes

- **No database work on the hot path.** Rooms are derived from the user pair,
  so routing a message needs no lookup. The worker creates the `chat_rooms`
  row and inserts messages in one transaction using `unnest` array
  parameters: two statements per batch, whatever its size.
- **A bad message cannot poison a batch.** Messages for unknown users and
  re-delivered ids are filtered in SQL and counted as `skipped`.
- **Persist-before-deliver.** A message is queued for storage before it is
  pushed to the recipient. If the queue is full, the sender gets an error and
  the recipient gets nothing, so a message is never seen but then lost.
- **Graceful shutdown order.** Stop HTTP, close sockets (1001), drain the
  persistence queue, then close the pool.
- **Migrations** are idempotent and run in one transaction under an advisory
  lock on every boot.

## Before production

- **Authentication is not implemented.** As the spec defines it, `user_id`
  is a plain query/body parameter, so any client can act as, or read the
  history of, any user. Put real auth (e.g. JWT checked in middleware and
  during the WebSocket handshake) in front of every endpoint, and check room
  membership in `/chat/history`, before exposing this publicly.
- Presigned PUTs don't cap upload size. Consider signing `Content-Length`,
  or adding an R2 lifecycle rule that removes unreferenced objects.
- One process holds the chat hub. Running more than one instance needs a
  shared fan-out layer, which the spec rules out deliberately.
