import AppKit
import XCTest
@testable import Mooziac

final class Localization20Tests: XCTestCase {

    func testAll20LanguagesPresentWithNativeMetadata() {
        let all = AppLanguage.allCases
        XCTAssertEqual(all.count, 20)

        let expectedCodes = [
            "en", "ru", "uk", "de", "fr", "es", "it", "pt", "pl", "nl",
            "tr", "ja", "ko", "zh-Hans", "ar", "hi", "vi", "id", "sv", "cs"
        ]
        XCTAssertEqual(all.map(\.rawValue), expectedCodes)

        let shortCodes = Set(all.map(\.shortCode))
        XCTAssertEqual(shortCodes.count, 20)

        for lang in all {
            XCTAssertFalse(lang.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertEqual(lang.shortCode.count, 2)
            XCTAssertEqual(lang.shortCode, lang.shortCode.uppercased())
            XCTAssertEqual(lang.isRTL, lang == .ar)
        }
    }

    func testAll19TargetLanguagesHaveCompleteNonEmptyTranslationTables() {
        let masterKeys = Set(LocalizationManager.allTranslationKeys)
        XCTAssertGreaterThanOrEqual(masterKeys.count, 300)

        for lang in AppLanguage.allCases where lang != .en {
            let table = LocalizationManager.translationTable(for: lang)
            XCTAssertEqual(
                Set(table.keys),
                masterKeys,
                "Translation key mismatch for language \(lang.rawValue)"
            )
            for (key, value) in table {
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty translation for key '\(key)' in \(lang.rawValue)"
                )
            }
        }

        // Spot-check genuine translations across representative keys & all 20 languages
        let criticalKeys = [
            "Audio Quality",
            "Maximum (up to 256 kbps)",
            "Check for Updates…",
            "Organum Music Player (Scroll to adjust volume)",
            "No Internet Connection",
            "Dynamic 32-bar reactive waves",
            "SETTINGS & OPTIONS",
            "Update & Relaunch",
            "Clear Listening History",
            "Reload Player Engine…"
        ]

        for lang in AppLanguage.allCases where lang != .en {
            for key in criticalKeys {
                let translated = LocalizationManager.translate(key, to: lang)
                XCTAssertNotEqual(
                    translated,
                    key,
                    "Expected localized translation (not English fallback) for '\(key)' in \(lang.rawValue)"
                )
            }
        }
    }

    func testLPickAndLTTranslateAndPersistAcrossAll20Languages() {
        let manager = LocalizationManager.shared
        let savedDefault = UserDefaults.standard.object(forKey: LocalizationManager.defaultsKey)
        let original = manager.currentLanguage
        // Ensure first loop iteration (.en) triggers didSet and persists even on clean EN runners
        manager.currentLanguage = .cs
        defer {
            manager.currentLanguage = original
            if let savedDefault {
                UserDefaults.standard.set(savedDefault, forKey: LocalizationManager.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: LocalizationManager.defaultsKey)
            }
        }

        var notificationCount = 0
        let token = NotificationCenter.default.addObserver(
            forName: LocalizationManager.didChangeNotification,
            object: nil,
            queue: nil
        ) { _ in
            notificationCount += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let expectedPlaylists: [AppLanguage: String] = [
            .en: "Playlists",
            .ru: "Плейлисты",
            .uk: "Плейлисти",
            .de: "Playlists",
            .fr: "Playlists",
            .es: "Playlists",
            .it: "Playlist",
            .pt: "Playlists",
            .pl: "Playlisty",
            .nl: "Afspeellijsten",
            .tr: "Çalma Listeleri",
            .ja: "プレイリスト",
            .ko: "재생목록",
            .zhHans: "播放列表",
            .ar: "قوائم التشغيل",
            .hi: "प्लेलिस्ट",
            .vi: "Danh sách phát",
            .id: "Daftar Putar",
            .sv: "Spellistor",
            .cs: "Playlisty",
        ]

        for lang in AppLanguage.allCases {
            manager.currentLanguage = lang
            XCTAssertEqual(manager.activeCode, lang.rawValue)
            XCTAssertEqual(UserDefaults.standard.string(forKey: LocalizationManager.defaultsKey), lang.rawValue)

            XCTAssertEqual(L("Playlists", "Плейлисты"), expectedPlaylists[lang])
            XCTAssertEqual(L("Playlists"), expectedPlaylists[lang])

            let quality = MusicAudioQuality.high.displayName
            XCTAssertEqual(quality, LocalizationManager.translate("Maximum (up to 256 kbps)", to: lang))

            let progress = ProgressStyle.waveform.displayName
            XCTAssertEqual(progress, LocalizationManager.translate("Dynamic 32-bar reactive waves", to: lang))

            let trayTooltip = L("Organum Music Player (Scroll to adjust volume)", "Organum — музыка (прокрутка регулирует громкость)")
            if lang == .ru {
                XCTAssertEqual(trayTooltip, "Organum — музыка (прокрутка регулирует громкость)")
            } else {
                XCTAssertEqual(trayTooltip, LocalizationManager.translate("Organum Music Player (Scroll to adjust volume)", to: lang))
            }
        }

        XCTAssertGreaterThanOrEqual(notificationCount, 19)
    }

    func testDynamicInterpolatedStringsTranslateCleanly() {
        let manager = LocalizationManager.shared
        let original = manager.currentLanguage
        defer { manager.currentLanguage = original }

        for lang in [AppLanguage.uk, .de, .fr, .ja, .ko, .zhHans, .ar, .tr, .pl] {
            manager.currentLanguage = lang

            let signedIn = L("Signed In (alexey@33rd.pro)", "Вход выполнен (alexey@33rd.pro)")
            XCTAssertTrue(signedIn.hasSuffix(" (alexey@33rd.pro)"), "Missing account suffix for \(lang)")
            XCTAssertFalse(signedIn.hasPrefix("Signed In"), "Expected translated prefix for \(lang)")

            let renameHint = L("Click to rename \"Chill Mix\"", "Нажмите, чтобы переименовать «Chill Mix»")
            XCTAssertTrue(renameHint.contains("Chill Mix"), "Expected playlist name preserved for \(lang)")
            XCTAssertFalse(renameHint.hasPrefix("Click to rename"), "Expected translated rename prompt for \(lang)")

            let folderSearch = L("Search in folder \"Synthwave\"...", "Поиск в папке «Synthwave»...")
            XCTAssertTrue(folderSearch.contains("Synthwave"), "Expected folder name preserved for \(lang)")
            XCTAssertFalse(folderSearch.hasPrefix("Search in folder"), "Expected translated search prompt for \(lang)")

            let playlistSearch = L("Search tracks in Late Night...", "Поиск в «Late Night»...")
            XCTAssertTrue(playlistSearch.contains("Late Night"), "Expected playlist name preserved for \(lang)")
            XCTAssertFalse(playlistSearch.hasPrefix("Search tracks in"), "Expected translated search prompt for \(lang)")

            let loginErr = L("Launch at Login failed: EPERM", "Ошибка автозапуска: EPERM")
            XCTAssertTrue(loginErr.contains("EPERM"))
            XCTAssertFalse(loginErr.hasPrefix("Launch at Login failed"), "Expected translated error for \(lang)")
        }
    }

    func testSystemPreferredLanguageResolution() {
        XCTAssertEqual(AppLanguage.resolvePreferredLanguage(from: ["uk-UA"]), .uk)
        XCTAssertEqual(AppLanguage.resolvePreferredLanguage(from: ["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolvePreferredLanguage(from: ["zh-CN"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolvePreferredLanguage(from: ["pt-BR"]), .pt)
        XCTAssertEqual(AppLanguage.resolvePreferredLanguage(from: ["ar-EG"]), .ar)
        XCTAssertEqual(AppLanguage.resolvePreferredLanguage(from: ["in-ID"]), .id)
        XCTAssertEqual(AppLanguage.resolvePreferredLanguage(from: ["zz-ZZ", "de-DE"]), .de)
        XCTAssertEqual(AppLanguage.resolvePreferredLanguage(from: ["zz-ZZ"]), .en)
    }

    @MainActor
    func testSettingsPanelLanguageButtonShortCodeAndUpdateButton() {
        let manager = LocalizationManager.shared
        let original = manager.currentLanguage
        defer { manager.currentLanguage = original }

        let vc = MainViewController()
        vc.view.frame = NSRect(x: 0, y: 0, width: 360, height: 480)
        vc.view.layoutSubtreeIfNeeded()
        let player = vc.dynamicIslandPlayer

        func findUpdateButton(in view: NSView) -> SettingsLinkButton? {
            if let btn = view as? SettingsLinkButton,
               btn.identifier == NSUserInterfaceItemIdentifier("SettingsUpdateButton") {
                return btn
            }
            for sub in view.subviews {
                if let found = findUpdateButton(in: sub) {
                    return found
                }
            }
            return nil
        }

        let updateBtn = findUpdateButton(in: player.settingsContainerView)
        XCTAssertNotNil(updateBtn, "Expected SettingsUpdateButton in SettingsPanel utility bar")
        XCTAssertEqual(updateBtn?.action, #selector(DynamicIslandPlayerView.handleCheckForUpdatesTapped))
        XCTAssertEqual(player.settingsLanguageButton?.action, #selector(DynamicIslandPlayerView.handleLanguageToggleTapped))

        for lang in [AppLanguage.en, .ru, .uk, .ja, .ar, .de, .cs] {
            manager.currentLanguage = lang
            player.refreshSettingsLocalization()
            XCTAssertEqual(player.settingsLanguageButton?.title, "🌐 \(lang.shortCode)")
            XCTAssertEqual(updateBtn?.toolTip, LocalizationManager.translate("Check for Updates…", to: lang))
            XCTAssertEqual(updateBtn?.title, "↻ \(LocalizationManager.translate("Updates", to: lang))")
        }
    }

    @objc private func dummyMenuAction() {}

    func testContextMenuLanguageMenuListsAll20LanguagesAndActiveCheckmark() {
        let manager = LocalizationManager.shared
        let original = manager.currentLanguage
        defer { manager.currentLanguage = original }

        for active in [AppLanguage.en, .uk, .ja, .ar, .zhHans] {
            manager.currentLanguage = active
            let menu = StatusItemManager.makeLanguageMenu(target: self, action: #selector(dummyMenuAction))
            XCTAssertEqual(menu.items.count, 20)
            XCTAssertEqual(menu.items.map(\.title), AppLanguage.allCases.map(\.displayName))

            let checkedItems = menu.items.filter { $0.state == .on }
            XCTAssertEqual(checkedItems.count, 1)
            XCTAssertEqual(checkedItems.first?.representedObject as? String, active.rawValue)
            XCTAssertEqual(checkedItems.first?.title, active.displayName)
        }
    }
}
