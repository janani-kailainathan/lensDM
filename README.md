You are a Senior Distributed Systems & Backend Engineer. Build the complete, production-ready Go (Golang 1.22+) backend for "lensDM," a TikTok-style short-form media and real-time chat platform.

### 1. STRICT ARCHITECTURAL CONSTRAINTS
- **Resource Target:** Must run smoothly on a single 1 vCPU, 1GB RAM server. Keep total idle RAM usage under 50MB.
- **Zero Media Proxying:** Never accept binary files (images, audio, video) on this server. Generate presigned Cloudflare R2 URLs so mobile clients upload directly to object storage.
- **No External Brokers:** Do not use Redis or RabbitMQ. Use Go channels, `sync.RWMutex`, and an in-memory cache (`patrickmn/go-cache` or `dgraph-io/ristretto`) to maximize RAM efficiency.
- **Clean Architecture:** Use `go-chi/chi/v5` for routing, `jackc/pgx/v5/pgxpool` for PostgreSQL, `aws-sdk-go-v2` (S3 client) for Cloudflare R2, and `gorilla/websocket` for real-time chat.

### 2. REQUIRED DIRECTORY STRUCTURE
Generate the complete codebase following this exact structure:
```text
backend/
├── cmd/
│   └── api/
│       └── main.go              # Entrypoint, graceful shutdown, cron housekeeping
├── internal/
│   ├── config/
│   │   └── config.go            # Environment variables loader
│   ├── database/
│   │   ├── postgres.go          # pgxpool setup & migrations runner
│   │   └── migrations.sql       # Complete SQL schema (users, posts, pgvector, chat)
│   ├── storage/
│   │   └── r2.go                # Cloudflare R2 Presigned PutObject URL generator
│   ├── feed/
│   │   ├── handler.go           # HTTP handlers for feed & post creation
│   │   └── service.go           # pgvector cosine similarity queries + RAM caching
│   └── chat/
│       ├── hub.go               # In-memory WebSocket Hub (Register/Unregister/Broadcast)
│       ├── client.go            # WebSocket read/write pumps
│       └── worker.go            # Non-blocking async batch worker writing to Postgres
├── docker-compose.local.yml     # Local Postgres (pgvector) + MinIO (R2 mock)
├── go.mod
└── README.md
```

### 3. CORE FEATURES TO IMPLEMENT
1. **Database & Vector Recommendations (`internal/database` & `internal/feed`):**
   - Enable `vector` extension (`pgvector`).
   - Create tables: `users`, `posts` (with `image_r2_key`, `audio_r2_key`, `content_embedding vector(3)`), `user_preferences` (`preference_embedding vector(3)`), `chat_rooms`, and `chat_messages`.
   - Add an HNSW cosine index on `posts(content_embedding)` and a composite index `(room_id, created_at DESC)` on `chat_messages`.
   - Implement `GET /api/v1/feed?user_id=...` using `<=>` cosine distance, caching trending fallback feeds in local server RAM for 30 seconds.
   - Implement `POST /api/v1/posts` to save post metadata after the client finishes uploading to R2.

2. **Zero-Egress Presigned Uploads (`internal/storage`):**
   - Implement `POST /api/v1/upload-url` accepting `{"file_type": "image/webp" | "audio/aac", "purpose": "post" | "chat"}`.
   - Return a 5-minute presigned S3/R2 PUT URL and the final public CDN object key.

3. **Non-Blocking Real-Time WebSocket Chat (`internal/chat`):**
   - Implement `GET /api/v1/chat/ws?user_id=...` upgrading to a WebSocket connection.
   - Maintain a thread-safe `map[string]*Client` in the Hub. When a message (`text` or `image` URL) arrives, deliver it immediately to the target user's socket if online (<5ms).
   - Push every message packet into a buffered Go channel (`chan MessagePacket`). Implement a background worker pool that batches messages (every 50 messages or every 2 seconds) and bulk-inserts them into PostgreSQL so database latency never blocks live chat.
   - Implement `GET /api/v1/chat/history?room_id=...&cursor=...` using cursor-based timestamp pagination (`LIMIT 20`).

4. **Automated 30-Day Retention Cron (`cmd/api/main.go`):**
   - Run a background goroutine ticker every 24 hours that executes `DELETE FROM chat_messages WHERE created_at < NOW() - INTERVAL '30 days';` to keep database storage near zero.

### 4. DELIVERABLES
Write complete, compiling, error-handled Go code for every file in the directory tree—no placeholders or `// TODO` comments. Include unit/integration tests for the R2 presigner, WebSocket Hub delivery, and database batch worker, plus exact terminal commands to spin up `docker-compose.local.yml` and run the server.
