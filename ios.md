You are a Senior iOS Systems & Media Engineer. Build the complete, production-ready native iOS application in Swift 5.10+ and SwiftUI for "lensDM," a TikTok-style photo+audio loop and real-time chat platform.

### 1. STRICT ARCHITECTURAL CONSTRAINTS
- **Zero-Lag Media Engine:** Use native `AVFoundation`, `CoreImage` (Metal-backed), and `AVQueuePlayer` / `AVPlayerLooper`. Do not use heavy third-party media or filter SDKs.
- **Direct-to-Edge Uploads:** Never send binary media files to the Go backend. Request a presigned R2 PUT URL from `POST /api/v1/upload-url`, upload compressed WebP/JPEG and AAC files directly to Cloudflare R2 via `URLSession`, and then POST the metadata JSON to `/api/v1/posts`.
- **Memory Discipline:** Pre-fetch the image and audio assets for the next 2 feed items in the background and aggressively release off-screen buffers so RAM stays below 150MB during fast scrolling.
- **Decentralized Chat Backup:** Because the backend deletes chat messages older than 30 days, store full local chat history in SQLite/SwiftData and back it up automatically to the user's personal iCloud Documents container.

### 2. REQUIRED DIRECTORY STRUCTURE
Generate the complete Xcode project source structure:
```text
LensDMiOS/
├── App/
│   ├── LensDMApp.swift        # App entrypoint & background lifecycle hooks
│   └── AppConfig.swift             # API base URL & CDN base URL constants
├── Core/
│   ├── Network/
│   │   ├── APIClient.swift         # Async/await HTTP client + R2 direct PUT uploader
│   │   └── WebSocketManager.swift  # URLSessionWebSocketTask with auto-reconnect
│   ├── Media/
│   │   ├── AudioLoopPlayer.swift   # Seamless AVPlayerLooper manager
│   │   └── ImagePrefetcher.swift   # Disk + memory cache for upcoming feed items
│   └── Storage/
│       ├── LocalChatStore.swift    # Local persistence for chat history
│       └── iCloudBackupManager.swift #Ubiquity container backup & restore
├── Features/
│   ├── Feed/
│   │   ├── FeedView.swift          # Vertical paging full-screen TikTok-style feed
│   │   ├── FeedPostCell.swift      # Synced image + audio playback + like/subscribe UI
│   │   └── FeedViewModel.swift     # Cursor pagination & prefetch orchestration
│   ├── Camera/
│   │   ├── CameraView.swift        # Live camera preview with filter carousel
│   │   ├── CameraEngine.swift      # AVCaptureSession + real-time CoreImage Metal shaders
│   │   └── AudioPickerSheet.swift  # Select & trim background audio track
│   └── Chat/
│       ├── ChatRoomView.swift      # Real-time WebSocket UI + photo attachment upload
│       └── ChatViewModel.swift     # Cursor history loading + WebSocket packet routing
```

### 3. CORE FEATURES TO IMPLEMENT
1. **Vertical Photo+Audio Feed (`Features/Feed`):**
   - Implement full-screen vertical snap scrolling (`TabView` with `.page` or `ScrollView` with `.scrollTargetBehavior(.paging)`).
   - When a cell becomes active, immediately display the cached image and start looping its paired `.aac`/`.mp3` audio track via `AVPlayerLooper`. Pause audio instantly when scrolled off-screen.
2. **GPU Camera Filters & Audio Pairing (`Features/Camera`):**
   - Build a real-time Metal-backed `CIContext` camera pipeline supporting live filters (Warm, Moody, Film Grain, Skin Smooth, Noir) at 60fps.
   - Capture final photo constrained to `1080x1920`, compress to high-efficiency format, pair with a selected audio track key, upload to R2 via presigned URL, and publish to `POST /api/v1/posts`.
3. **Real-Time WebSocket Chat & iCloud Backup (`Features/Chat` & `Core/Storage`):**
   - Connect to `ws://<HOST>/api/v1/chat/ws?user_id=...` using `URLSessionWebSocketTask` with exponential backoff reconnection and ping/pong keepalive.
   - Support sending both text messages and photo messages (uploaded first to R2, then sent as `{"type": "image", "body": "<CDN_URL>"}`).
   - Implement `iCloudBackupManager` using `FileManager.default.url(forUbiquityContainerIdentifier: nil)` to export and restore the encrypted local chat archive (`lensdm_chat_backup.enc`) to the user's personal iCloud Drive.

### 4. DELIVERABLES
Write complete, compiling, production-ready Swift code for every file listed above—no placeholders or `// TODO` comments. Include exact `Info.plist` permission keys (`NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `NSUbiquitousContainers`) and Xcode capability setup instructions.

