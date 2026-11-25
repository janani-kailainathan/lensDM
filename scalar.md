You are a Senior API Architect & Go Backend Engineer. Set up interactive, zero-bloat API documentation for "Project Loop" using **Scalar** (for REST endpoints) and a built-in **WebSocket Playground** (for real-time chat) directly inside our Go (`go-chi/chi/v5`) backend.

### 1. STRICT CONSTRAINTS
- **Zero Server RAM Overhead:** Do not bundle heavy Swagger UI binaries or Node.js doc generators. Load Scalar via CDN (`@scalar/api-reference`) pointing to a clean static `docs/openapi.yaml` file.
- **Single Source of Truth:** Ensure every schema, query parameter, header, and JSON payload matches our exact Go structs, Swift `Codable` models, and Kotlin data classes.
- **Complete Coverage:** Document both the HTTP REST endpoints (`/api/v1/...`) and the WebSocket real-time chat wire protocol (`/api/v1/chat/ws`).

### 2. REQUIRED DIRECTORY STRUCTURE
Add/update these files in the backend repository:
```text
backend/
├── docs/
│   ├── openapi.yaml          # Complete OpenAPI 3.1.0 spec for all REST endpoints
│   └── asyncapi.yaml         # Complete AsyncAPI 3.0.0 spec for WebSocket chat packets
└── internal/
    └── docs/
        └── handler.go        # Chi routes serving /openapi.yaml, /asyncapi.yaml, /docs, and /ws-docs
```

### 3. SPECIFICATIONS TO GENERATE
1. **`docs/openapi.yaml` (OpenAPI 3.1.0):**
   - Configure `servers` with `http://localhost:8080` (Local Dev) and `https://projectloop.app` (Production).
   - Document all REST routes with realistic example payloads and error responses (`400`, `401`, `429`, `500`):
     - `GET /api/v1/feed` (`user_id`, `cursor`, `limit` query params -> returns list of posts with `image_url`, `audio_url`, `likes_count`, `created_at`).
     - `POST /api/v1/upload-url` (`{"file_type": "image/webp" | "audio/aac", "purpose": "post" | "chat"}` -> returns `upload_url`, `object_key`, `cdn_url`).
     - `POST /api/v1/posts` (`{"user_id": "...", "image_r2_key": "...", "audio_r2_key": "..."}` -> returns `201 Created`).
     - `POST /api/v1/posts/{id}/like` (`{"user_id": "..."}` -> updates like count & `pgvector` user preference embedding).
     - `GET /api/v1/chat/history` (`room_id`, `cursor`, `limit` -> cursor-paginated message list).
2. **`docs/asyncapi.yaml` (AsyncAPI 3.0.0):**
   - Document the WebSocket channel `ws://localhost:8080/api/v1/chat/ws?user_id={user_id}`.
   - Define exact JSON message schemas for inbound/outbound packets (`type: "text"` and `type: "image"` with `room_id`, `sender_id`, `target_id`, `body`, `created_at`).
3. **Scalar UI + Live WebSocket Tester (`internal/docs/handler.go`):**
   - Mount `GET /openapi.yaml` and `GET /asyncapi.yaml` serving the raw YAML specs with `Access-Control-Allow-Origin: *`.
   - Mount `GET /docs` rendering the **Scalar API Reference** UI (`https://jsdelivr.net`) configured with modern dark mode (`purple` or `kepler` theme), `defaultHttpClient: { targetKey: 'swift', clientKey: 'nsurlsession' }`, and a top navigation link to `/ws-docs`.
   - Mount `GET /ws-docs` serving a clean, self-contained HTML/JS **Interactive WebSocket Chat Playground** that fetches `/asyncapi.yaml` to display packet schemas and lets developers connect as `user_id`, send JSON text/image packets to `ws://localhost:8080/api/v1/chat/ws`, and inspect live incoming WebSocket frames locally.
   - Wire `docs.RegisterRoutes(r)` into `cmd/api/main.go`.

### 4. DELIVERABLES
Write complete, valid YAML and compiling Go code for every file above—no placeholders or `// TODO` comments—and provide the exact `http://localhost:8080/docs` and `http://localhost:8080/ws-docs` verification steps.

