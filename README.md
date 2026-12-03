<div align="center">

<a href="https://organum.33rd.pro">
  <img src="Resources/MOOZIAC_transparent.png" alt="Organum Logo" width="128" height="128">
</a>

# Organum

**Native macOS YouTube Music & 4K Video Menu Bar Player — Pure Swift & AppKit, Zero Electron.**  
*Нативный плеер YouTube Music и 4K-видео для строки меню macOS — чистый Swift и AppKit, без Electron.*

<p align="center">
  <a href="https://organum.33rd.pro"><img alt="Website" src="https://img.shields.io/badge/Website-organum.33rd.pro-DEB863?style=for-the-badge&logo=apple&logoColor=white"></a>
  <a href="https://github.com/UniversalSDK/Organum/releases/latest"><img alt="Latest Release" src="https://img.shields.io/github/v/release/UniversalSDK/Organum?display_name=release&style=for-the-badge&color=DEB863"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13.0%2B-000000?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Apple Notarized" src="https://img.shields.io/badge/Apple-Developer%20ID%20Notarized-34C759?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Languages" src="https://img.shields.io/badge/Languages-20%20Native-8B7BFF?style=for-the-badge">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/License-MIT-lightgrey?style=for-the-badge"></a>
</p>

<p align="center">
  <a href="https://github.com/UniversalSDK/Organum/releases/latest/download/Organum.dmg">
    <img src="https://img.shields.io/badge/Download-Organum.dmg-DEB863?style=for-the-badge&logo=apple&logoColor=white" height="38">
  </a>
  &nbsp;
  <a href="https://github.com/UniversalSDK/Organum/releases/latest/download/Organum.zip">
    <img src="https://img.shields.io/badge/Download-Organum.zip-2B2B30?style=for-the-badge&logo=zip&logoColor=white" height="38">
  </a>
</p>

</div>

---

## English

**Organum** is a fast, luxury-crafted native macOS client for **YouTube Music** and **YouTube 4K video**, engineered in pure Swift & AppKit by **Alexey Egelskiy** (derived from the MIT-licensed Mooziac codebase). Signed with Apple Developer ID and notarized by Apple for seamless Gatekeeper verification.

### Key Features

- **Menu Bar Dynamic Island Player:** Lives quietly in your macOS menu bar with deep obsidian & brushed brass (`#DEB863`) artwork-adaptive themes.
- **Native Media Keys & Hold-to-Seek:** Instant hardware `F7` / `F8` / `F9` controls plus hold-to-seek and invisible 1 mm trackpad edge volume control.
- **High-Bitrate Audio & 4K Video:** Streaming quality up to `256 kbps AAC` / `160 kbps Opus`, hardware-accelerated VP9/AV1/H.264 playback, SponsorBlock, and local lossless playback (`FLAC`, `ALAC`, `WAV`, `MP3`, `M4A`).
- **3D Synchronized Lyrics:** Real-time line-by-line LRC lyrics stage with ambient cover-art backdrop.
- **20 Native Languages:** English, Русский, Українська, Deutsch, Français, Español, Italiano, Português, Polski, Nederlands, Türkçe, 日本語, 한국어, 简体中文, العربية, हिन्दी, Tiếng Việt, Bahasa Indonesia, Svenska, Čeština.
- **Cloud Auto-Updates & Homebrew:** Built-in in-place updater via `organum.33rd.pro` / GitHub Releases plus official Homebrew Cask tap.

### Installation

#### Option 1 — Homebrew Cask (Recommended)
```bash
brew install --cask universalsdk/organum/organum
```

Upgrade later with:
```bash
brew upgrade --cask organum
```

#### Option 2 — Direct Download (Notarized DMG / ZIP)
Download **`Organum.dmg`** or **`Organum.zip`** from **[organum.33rd.pro](https://organum.33rd.pro)** or **[GitHub Releases](https://github.com/UniversalSDK/Organum/releases/latest)** and drag `Organum.app` to `/Applications`.

### Building from Source

```bash
git clone https://github.com/UniversalSDK/Organum.git
cd Organum
swift test
./scripts/release_organum.sh
```

---

## Русский

**Organum** — нативный клиент **YouTube Music** и **YouTube 4K-видео** для строки меню macOS, созданный на чистом Swift и AppKit разработчиком **Алексеем Егельским** (на основе открытого проекта Mooziac под лицензией MIT). Приложение подписано сертификатом **Apple Developer ID** и прошло **Apple Notarization**.

### Основные возможности

- **Плеер в строке меню (Dynamic Island):** всегда под рукой в трее macOS с тёмной обсидиановой темой, латунным акцентом (`#DEB863`) и адаптацией под обложку трека.
- **Аппаратные клавиши и жесты трекпада:** мгновенная реакция на `F7` / `F8` / `F9`, перемотка удержанием клавиши и невидимая регулировка громкости по краю трекпада.
- **Высокое качество звука и 4K-видео:** поддержка до `256 kbps AAC` / `160 kbps Opus`, аппаратное декодирование видео, SponsorBlock и локальное воспроизведение Lossless (`FLAC`, `ALAC`, `WAV`, `MP3`, `M4A`).
- **3D-синхронизированные тексты песен:** построчная визуализация текстов (LRC) в реальном времени.
- **20 языков интерфейса:** полная локализация меню, настроек и плеера (включая русский, українську, английский, немецкий, японский, арабский и др.).
- **Автообновления и Homebrew:** автоматическая проверка обновлений внутри приложения и установка через Homebrew Cask.

### Установка

#### Способ 1 — Homebrew Cask
```bash
brew install --cask universalsdk/organum/organum
```

#### Способ 2 — Прямая загрузка (Notarized DMG / ZIP)
Скачайте **`Organum.dmg`** или **`Organum.zip`** с **[organum.33rd.pro](https://organum.33rd.pro)** или из **[GitHub Releases](https://github.com/UniversalSDK/Organum/releases/latest)** и перетащите `Organum.app` в папку `Программы` (`/Applications`).

---

## License & Attribution

Licensed under the [MIT License](LICENSE).  
Copyright (c) 2026 ThreeTen (original Mooziac project)  
Copyright (c) 2026 Alexey Egelskiy ([UniversalSDK](https://github.com/UniversalSDK))
