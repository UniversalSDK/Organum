# Security Policy

**Organum** is a native macOS application signed with an **Apple Developer ID Application** certificate (`QG9X3T2SAB`) and notarized by Apple (`xcrun notarytool`) with Hardened Runtime enabled.

---

## Supported Versions

| Version | Supported | Distribution |
| ------- | --------- | ------------ |
| `1.4.x` | Yes       | Notarized DMG / ZIP via `organum.33rd.pro`, GitHub Releases, Homebrew Cask |
| `< 1.4` | No        | Please upgrade to the latest release |

Latest releases are published exclusively on [organum.33rd.pro](https://organum.33rd.pro) and [UniversalSDK/Organum Releases](https://github.com/UniversalSDK/Organum/releases).

---

## Security & Privacy Architecture

1. **WebKit & Google Account Isolation**  
   YouTube Music runs inside an embedded macOS `WKWebView`. Authentication happens directly with Google/YouTube via native WebKit cookies — Organum never collects or stores your credentials.
2. **Anonymous Telemetry (Opt-Out Available)**  
   Organum may send anonymous aggregate usage events (such as app launch and selected language/theme, without song titles, URLs, or personal data) using an anonymous random client UUID (`Organum_gaClientId`). Users can disable telemetry at any time.
3. **Subprocess Safety**  
   Helper binaries (`yt-dlp`, `ffmpeg`) are invoked using structured `Process` argument arrays rather than shell interpolation.
4. **Hardened Runtime & Apple Notarization**  
   Release builds are signed with `--options runtime --timestamp` and notarized via Apple's Notary Service.

---

## Reporting a Vulnerability

Please report security issues responsibly via [GitHub Private Security Advisories](https://github.com/UniversalSDK/Organum/security/advisories/new) on `UniversalSDK/Organum`.
