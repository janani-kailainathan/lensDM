You are a Senior Android Systems & Media Engineer. Build the complete, production-ready native Android application in Kotlin 2.0+ and Jetpack Compose for "lensDM," a TikTok-style photo+audio loop and real-time chat platform.

### 1. STRICT ARCHITECTURAL CONSTRAINTS
- **Zero-Lag Media Engine:** Use Android Jetpack `CameraX` with `ImageAnalysis` / OpenGL ES shaders, `Media3 ExoPlayer` (with `REPEAT_MODE_ONE`) for audio loops, and `Coil` for aggressive disk/memory image pre-fetching.
- **Direct-to-Edge Uploads:** Never send binary media files to the Go backend. Request a presigned R2 PUT URL from `POST /api/v1/upload-url`, upload compressed WebP images and AAC audio directly to Cloudflare R2 via `OkHttp`, and then POST metadata JSON to `/api/v1/posts`.
- **Memory Discipline:** Pre-fetch the next 2 feed items' images and audio buffers using `ExoPlayer` pre-caching and release off-screen bitmaps cleanly.
- **Zero-Cost Google Drive Backup:** Because the backend deletes messages older than 30 days, store full local chat history in a local `Room` SQLite database and back it up automatically to the user's hidden Google Drive `appDataFolder` via the Google Drive REST API.

### 2. REQUIRED DIRECTORY STRUCTURE
Generate the complete Android Gradle module source structure:
```text
app/src/main/java/com/lensdm/app/
├── MainActivity.kt                  # Navigation host & permission handler
├── di/
│   └── AppModule.kt                 # Dependency injection (OkHttp, Room, ExoPlayer)
├── core/
│   ├── network/
│   │   ├── ApiService.kt            # Retrofit/OkHttp API + direct R2 binary PUT uploader
│   │   └── ChatWebSocketClient.kt   # OkHttp WebSocket with auto-reconnect & StateFlow
│   ├── media/
│   │   ├── AudioLoopManager.kt      # Media3 ExoPlayer seamless loop controller
│   │   └── FeedPrefetcher.kt        # Coil image + ExoPlayer cache preloader
│   └── storage/
│       ├── ChatDatabase.kt          # Room DB & DAOs for local message archive
│       └── GoogleDriveBackupManager.kt # OAuth2 DriveScopes.DRIVE_APPDATA backup/restore
├── features/
│   ├── feed/
│   │   ├── FeedScreen.kt            # VerticalPager full-screen TikTok-style feed
│   │   ├── FeedPostItem.kt          # Synced image + audio playback + like/follow UI
│   │   └── FeedViewModel.kt         # StateFlow feed pagination & prefetch triggers
│   ├── camera/
│   │   ├── CameraScreen.kt          # CameraX preview with real-time shader filter bar
│   │   ├── ShaderEffectProcessor.kt # CameraX GL shader processor for live filters
│   │   └── AudioSelectorSheet.kt    # Select background audio track for photo
│   └── chat/
│       ├── ChatRoomScreen.kt        # Real-time WebSocket chat UI + image picker upload
│       └── ChatViewModel.kt         # Cursor history pagination + WebSocket sync
```

### 3. CORE FEATURES TO IMPLEMENT
1. **Vertical Photo+Audio Feed (`features/feed`):**
   - Implement full-screen vertical snap scrolling using Compose `VerticalPager`.
   - Synchronize `VerticalPager` settled page index with `AudioLoopManager` (`ExoPlayer` set to `Player.REPEAT_MODE_ONE`) so the paired audio starts instantly on page focus and pauses immediately on swipe.
2. **CameraX Real-Time Filters & WebP Compression (`features/camera`):**
   - Configure `CameraX` (`Preview` + `ImageCapture`) with a real-time GL shader effect pipeline supporting live filters (Warm, Vintage, Noir, Soft Glow, High Contrast).
   - Capture at `1080x1920`, compress on-device to `Bitmap.CompressFormat.WEBP_LOSSY` (quality 82), upload directly to R2 via presigned URL, and register the post via `POST /api/v1/posts`.
3. **Real-Time WebSocket Chat & Google Drive AppData Backup (`features/chat` & `core/storage`):**
   - Connect to `ws://<HOST>/api/v1/chat/ws?user_id=...` using `OkHttp` `WebSocketListener` with automatic reconnection and ping intervals.
   - Support sending text and image attachments (upload to R2 first, then send `{"type": "image", "body": "<CDN_URL>"}` over the socket) while mirroring every sent/received message into the local `Room` database.
   - Implement `GoogleDriveBackupManager` using Google Sign-In with `DriveScopes.DRIVE_APPDATA` to export the local Room SQLite file (`lensdm_chat_backup.enc`) directly into the hidden `appDataFolder` on the user's personal Google Drive—and restore it on a new device.

### 4. DELIVERABLES
Write complete, compiling, production-ready Kotlin code for every file in the directory tree—no placeholders or `// TODO` comments. Include the complete `build.gradle.kts` dependencies, `AndroidManifest.xml` permissions, and exact Google Cloud Console OAuth 2.0 SHA-1 setup instructions.

