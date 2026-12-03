# Distribution Model: Developer ID & Apple Notarization

Organum is distributed directly via **Apple Developer ID** (`Developer ID Application`) and **Apple Notarization** (`organum.33rd.pro`, GitHub Releases, and Homebrew Cask) rather than the Mac App Store.

## Why Direct Developer ID Distribution Is Required

Like other native macOS power-user utilities (e.g. Dopamine), Organum relies on capabilities restricted by Mac App Store Sandbox and App Review Guidelines:

1. **Private Framework Integration (Guideline 2.5.1):** `EdgeVolumeEngine.swift` uses Apple's private `MultitouchSupport.framework` (`MTDeviceCreateList`, `MTRegisterContactFrameCallback`) for invisible 1 mm trackpad edge volume sliders and corner taps.
2. **Runtime Helper Execution & Self-Updater (Guideline 2.5.2 & App Sandbox):** `DependencyManager.swift` manages `yt-dlp` helper tools in Application Support, and `UpdateManager.swift` performs verified SHA-256 in-app updates via `organum.33rd.pro` / GitHub Releases.
3. **Hardened Runtime Entitlements & Global Media Keys:** `Mooziac.entitlements` enables WebKit JIT (`allow-jit`, `allow-unsigned-executable-memory`), `disable-library-validation` (optional `libmpv` playback), and `GlobalHotKeyManager.swift` installs a `CGEvent` tap for `F7`/`F8`/`F9` media keys and hold-to-seek.
4. **Third-Party Media Integration (Guidelines 5.2.3 & 5.2.1):** Embedded `WKWebView` playback for YouTube Music / YouTube with ad-blocking extensions and optional offline downloading.

All release binaries (`Organum.app`, `Organum.dmg`, and `Organum.zip`) are signed with Hardened Runtime (`--options runtime --timestamp`) and notarized & stapled by Apple's Notary Service so Gatekeeper verifies them cleanly out of the box.
