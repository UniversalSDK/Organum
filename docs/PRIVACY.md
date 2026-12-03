# Privacy Policy for Organum

Organum is built with a local-first, privacy-respecting architecture.

## 1. Local Storage
- Custom playlists, listening history, offline audio libraries, and preferences are stored locally on your Mac (`~/Library/Application Support/Mooziac/` and standard macOS `UserDefaults`).
- YouTube Music authentication runs directly inside macOS `WKWebView` using Apple's native WebKit cookie store. Your Google credentials never pass through any intermediate Organum server.

## 2. Anonymous Telemetry (Optional, Opt-Out)
- Organum sends minimal, strictly non-PII usage events (e.g. `app_launch`, `track_play` mode `online`/`offline`, selected `language`, `theme`, `audio_quality`) to Google Analytics 4 using an anonymous random UUID (`Organum_gaClientId`).
- **Never collected:** song titles, artist names, video IDs, search queries, URLs, account emails, or file paths.
- You can opt out of analytics at any time via `defaults write app.mooziac.mac Organum_analyticsOptOut -bool true`.

## 3. Discord Rich Presence
- When enabled by the user, Organum communicates locally over UNIX IPC (`/tmp/discord-ipc-*`) with the Discord desktop app running on the same Mac.

## 4. Contact
Open an issue on [UniversalSDK/Organum](https://github.com/UniversalSDK/Organum/issues).
