
#### lensDM: Master End-to-End Integration Checklist

#### 1. Environment & Infrastructure Handshake

Before testing mobile clients, confirm all external cloud services accept traffic with zero egress bottlenecks: 

* [ ] **Neon PostgreSQL Connection:** Go backend connects via pgxpool with SSL enabled (sslmode=require), and CREATE EXTENSION IF NOT EXISTS vector; runs cleanly without permission errors.
* [ ] **Cloudflare R2 CORS Policy:** R2 bucket CORS configuration explicitly permits PUT and GET requests from mobile clients (AllowedMethods: ["PUT", "GET", "HEAD"], AllowedHeaders: ["Content-Type"]).
* [ ] **Cloudflare CDN Custom Domain:** Public R2 domain (e.g., https://cdn.lensdm.com) resolves via HTTPS with Edge Caching enabled for .webp, .heic, .aac, and .mp3 extensions.
* [ ] **Caddy Reverse Proxy & WebSocket Upgrade:** Caddy forwards HTTP/HTTPS traffic to localhost:8080 and preserves Connection: Upgrade and Upgrade: websocket headers for /api/v1/chat/ws.

#### 2. API Contract & JSON Schema Alignment

Verify that Go structs, Swift Codable models, and Kotlin @Serializable data classes match field-for-field: 

#### A. Presigned Upload Contract (POST /api/v1/upload-url)

* [ ] **Request Payload:** {"file_type": "image/webp", "purpose": "post"}
* [ ] **Response Payload:** {"upload_url": "https://<r2-presigned-url>", "object_key": "posts/<uuid>.webp", "cdn_url": "https://cdn.lensdm.com/posts/<uuid>.webp"}
* [ ] **Verification:** Mobile app executes an HTTP PUT directly to upload_url with exact Content-Type header matching file_type, receiving HTTP 200 OK from Cloudflare R2 without touching the Go server.

#### B. Post Creation & Feed Retrieval (POST /api/v1/posts & GET /api/v1/feed)

* [ ] **Create Post Payload:** {"user_id": "<uuid>", "image_r2_key": "posts/<uuid>.webp", "audio_r2_key": "audio/<uuid>.aac"}
* [ ] **Feed Response Item:** {"id": "<uuid>", "user_id": "<uuid>", "username": "...", "image_url": "https://...", "audio_url": "https://...", "likes_count": 0, "created_at": "2026-11-25T00:00:00Z"}
* [ ] **Timestamp Format:** All timestamps across Go, Swift, and Kotlin strictly use ISO-8601 UTC (RFC3339 / 2026-11-25T05:41:00Z).

#### C. WebSocket Chat Packet Contract (GET /api/v1/chat/ws?user_id=<uuid>)

* [ ] **Wire Format:**

json

{
"id": "msg-uuid",
"room_id": "room-uuid",
"sender_id": "user-a-uuid",
"target_id": "user-b-uuid",
"type": "text",
"body": "Hello!",
"created_at": "2026-11-25T05:41:00Z"
}

Use code with caution.

Copy code text to clipboard.

* [ ] **Image-in-Chat Verification:** When type == "image", body contains the clean Cloudflare CDN URL string, and both iOS and Android render an inline image bubble instead of raw URL text.

#### 3. End-to-End Functional Test Scenarios

#### Scenario 1: Creator Flow (Camera -> Filter -> R2 -> Feed)

* [ ] Open camera on iOS and Android; verify live GPU shader filter runs at 60fps without UI freeze.
* [ ] Capture photo, confirm output resolution is capped at 1080x1920 and file size is < 350KB (.webp / .heic).
* [ ] Select background audio track and publish.
* [ ] Confirm post appears immediately in GET /api/v1/feed and plays synchronized image + seamless looping audio on the opposite platform (iOS post viewed on Android, and vice versa).

#### Scenario 2: Consumer Feed Scrolling & Memory Discipline

* [ ] Rapidly swipe through 30 consecutive posts on both iOS and Android.
* [ ] Verify audio stops immediately on the swiped-away post and starts within < 100ms on the newly focused post (confirming next-2 prefetch cache hits).
* [ ] Confirm mobile app RAM stays < 180MB and Go backend RAM stays < 60MB during continuous scrolling.

#### Scenario 3: Cross-Platform Real-Time Chat & Batch Persistence

* [ ] Open chat room between iOS User A and Android User B.
* [ ] Send 20 rapid messages back and forth; verify sub-10ms live delivery via WebSocket Hub.
* [ ] Kill and reopen both apps; call GET /api/v1/chat/history?room_id=<uuid> and verify all 20 messages were flushed by the Go async batch worker into Neon PostgreSQL in exact chronological order.
* [ ] Toggle Airplane Mode off/on on both devices; confirm WebSocket clients auto-reconnect within 3 seconds without duplicating messages.

#### Scenario 4: Decentralized Personal Cloud Backup (Zero Server Cost)

* [ ] **Android:** Trigger Google Sign-In with DriveScopes.DRIVE_APPDATA, run backup, clear app storage/reinstall, and verify full chat history restores from lensdm_chat_backup.enc in Google Drive.
* [ ] **iOS:** Trigger iCloud Documents backup, reinstall app on device/simulator signed into the same Apple ID, and verify chat history restores from lensdm_chat_backup.enc.
* [ ] **Backend Eviction Check:** Manually trigger the 30-day cleanup query on Neon (DELETE FROM chat_messages WHERE created_at < NOW() - INTERVAL '30 days';) and confirm older messages remain intact on both mobile clients via local/cloud restore.

#### 4. Production Load & Server Safety Gates

Run these final checks against your production VPS before public launch: 

* [ ] **Feed Throughput:** vegeta load test at **2,000 RPS** against /api/v1/feed passes with > 99.5% success and P99 latency < 100ms.
* [ ] **WebSocket Concurrency:** **5,000 simulated WebSocket clients** stay connected simultaneously while total server RAM remains < 150MB (well inside the 1GB VPS ceiling).
* [ ] **Systemd Auto-Recovery:** Kill the Go process (sudo kill -9 $(pidof server)) and verify systemd restarts the binary automatically in < 5 seconds.