import XCTest
@testable import Mooziac

final class MooziacTests: XCTestCase {
    func testSanity() {
        XCTAssertTrue(true)
    }

    func testGlobalShortcutsToggle() {
        let initial = GlobalHotKeyManager.shared.isEnabled
        var notificationFired = false
        let observer = NotificationCenter.default.addObserver(
            forName: GlobalHotKeyManager.didChangeStateNotification,
            object: nil,
            queue: .main
        ) { _ in
            notificationFired = true
        }

        GlobalHotKeyManager.shared.isEnabled = !initial
        XCTAssertEqual(GlobalHotKeyManager.shared.isEnabled, !initial)
        XCTAssertTrue(notificationFired)

        // Restore
        GlobalHotKeyManager.shared.isEnabled = initial
        NotificationCenter.default.removeObserver(observer)
    }

    func testKeyboardSeekModifiers() {
        var capturedOverlay = ""

        // Option + Left Arrow -> Rewind 15s
        let handledOptLeft = KeyboardCommandHandler.handle(keyCode: 123, modifierFlags: .option, isRepeat: false) { text in
            capturedOverlay = text
        }
        XCTAssertTrue(handledOptLeft)
        XCTAssertTrue(capturedOverlay.contains("Rewind 15s"))

        // Option + Right Arrow -> Forward 15s
        let handledOptRight = KeyboardCommandHandler.handle(keyCode: 124, modifierFlags: .option, isRepeat: false) { text in
            capturedOverlay = text
        }
        XCTAssertTrue(handledOptRight)
        XCTAssertTrue(capturedOverlay.contains("Forward 15s"))

        // Shift + Left Arrow -> Rewind 30s
        let handledShiftLeft = KeyboardCommandHandler.handle(keyCode: 123, modifierFlags: .shift, isRepeat: false) { text in
            capturedOverlay = text
        }
        XCTAssertTrue(handledShiftLeft)
        XCTAssertTrue(capturedOverlay.contains("Rewind 30s"))

        // Shift + Right Arrow -> Forward 30s
        let handledShiftRight = KeyboardCommandHandler.handle(keyCode: 124, modifierFlags: .shift, isRepeat: false) { text in
            capturedOverlay = text
        }
        XCTAssertTrue(handledShiftRight)
        XCTAssertTrue(capturedOverlay.contains("Forward 30s"))

        // Command + Arrow -> Passed through (returns false)
        let handledCmd = KeyboardCommandHandler.handle(keyCode: 124, modifierFlags: .command, isRepeat: false) { _ in }
        XCTAssertFalse(handledCmd)

        // Plain Left Arrow -> Standard 4s step
        let handledNormal = KeyboardCommandHandler.handle(keyCode: 123, modifierFlags: [], isRepeat: false) { text in
            capturedOverlay = text
        }
        XCTAssertTrue(handledNormal)
        XCTAssertTrue(capturedOverlay.contains("Rewind 4s"))
    }

    func testGestureSeekActions() {
        XCTAssertTrue(GestureAction.allCases.contains(.seekForward15))
        XCTAssertTrue(GestureAction.allCases.contains(.seekBackward15))
        XCTAssertTrue(GestureAction.allCases.contains(.seekForward30))
        XCTAssertTrue(GestureAction.allCases.contains(.seekBackward30))

        XCTAssertEqual(GestureAction.seekForward15.displayName, "Seek Forward 15s")
        XCTAssertEqual(GestureAction.seekBackward15.displayName, "Seek Backward 15s")
        XCTAssertEqual(GestureAction.seekForward30.displayName, "Seek Forward 30s")
        XCTAssertEqual(GestureAction.seekBackward30.displayName, "Seek Backward 30s")

        XCTAssertEqual(GestureAction.seekForward15.iconName, "goforward.15")
        XCTAssertEqual(GestureAction.seekBackward15.iconName, "gobackward.15")
        XCTAssertEqual(GestureAction.seekForward30.iconName, "goforward.30")
        XCTAssertEqual(GestureAction.seekBackward30.iconName, "gobackward.30")
    }

    func testUpdateActiveContextIndex() {
        let item1 = PlaylistItemRecord(id: "item1", playlistID: "p1", sortOrder: 0, refType: "yt", refID: "v1", ytVideoId: "v1", title: "Song 1")
        let item2 = PlaylistItemRecord(id: "item2", playlistID: "p1", sortOrder: 1, refType: "yt", refID: "v2", ytVideoId: "v2", title: "Song 2")
        let ctx = PlaylistManager.ActivePlaylistPlaybackContext(
            playlistID: "p1",
            items: [item1, item2],
            currentIndex: 0,
            localQueue: [],
            localQueueIndexByItemID: [:]
        )

        PlaylistManager.shared.setActiveContextForTesting(ctx)
        XCTAssertTrue(PlaylistManager.shared.hasActiveContext)
        XCTAssertEqual(PlaylistManager.shared.activeContext?.currentIndex, 0)

        PlaylistManager.shared.updateActiveContextIndex(1)
        XCTAssertEqual(PlaylistManager.shared.activeContext?.currentIndex, 1)
        XCTAssertEqual(PlaylistManager.shared.currentAnchorTrackID, "item2")

        // Out of bounds update is safely ignored
        PlaylistManager.shared.updateActiveContextIndex(5)
        XCTAssertEqual(PlaylistManager.shared.activeContext?.currentIndex, 1)

        PlaylistManager.shared.clearActiveContext()
        XCTAssertFalse(PlaylistManager.shared.hasActiveContext)
    }

    func testAdvancingStateManagement() {
        let item1 = PlaylistItemRecord(id: "item1", playlistID: "p1", sortOrder: 0, refType: "yt", refID: "v1", ytVideoId: "v1", title: "Song 1")
        let item2 = PlaylistItemRecord(id: "item2", playlistID: "p1", sortOrder: 1, refType: "yt", refID: "v2", ytVideoId: "v2", title: "Song 2")
        let ctx = PlaylistManager.ActivePlaylistPlaybackContext(
            playlistID: "p1",
            items: [item1, item2],
            currentIndex: 0,
            localQueue: [],
            localQueueIndexByItemID: [:]
        )

        PlaylistManager.shared.setActiveContextForTesting(ctx)
        XCTAssertFalse(PlaylistManager.shared.isAdvancing)

        PlaylistManager.shared.playTrackAtCurrentContextIndex()
        XCTAssertTrue(PlaylistManager.shared.isAdvancing)

        PlaylistManager.shared.completeAdvancing()
        XCTAssertFalse(PlaylistManager.shared.isAdvancing)

        // Clear active context should also reset advancing state
        PlaylistManager.shared.playTrackAtCurrentContextIndex()
        XCTAssertTrue(PlaylistManager.shared.isAdvancing)
        PlaylistManager.shared.clearActiveContext()
        XCTAssertFalse(PlaylistManager.shared.isAdvancing)
    }

    func testAdvancingTrackTransitionKeepsContext() {
        let item1 = PlaylistItemRecord(id: "item1", playlistID: "p1", sortOrder: 0, refType: "yt", refID: "v1", ytVideoId: "v1", title: "Song 1")
        let item2 = PlaylistItemRecord(id: "item2", playlistID: "p1", sortOrder: 1, refType: "yt", refID: "v2", ytVideoId: "v2", title: "Song 2 (Official Video)")
        let ctx = PlaylistManager.ActivePlaylistPlaybackContext(
            playlistID: "p1",
            items: [item1, item2],
            currentIndex: 0,
            localQueue: [],
            localQueueIndexByItemID: [:]
        )

        PlaylistManager.shared.setActiveContextForTesting(ctx)
        XCTAssertTrue(PlaylistManager.shared.playNextTrackInPlaylist())
        XCTAssertTrue(PlaylistManager.shared.isAdvancing)
        XCTAssertEqual(PlaylistManager.shared.activeContext?.currentIndex, 1)

        // Simulating the track change completion in ObserverBridge
        PlaylistManager.shared.completeAdvancing()
        XCTAssertFalse(PlaylistManager.shared.isAdvancing)
        XCTAssertTrue(PlaylistManager.shared.hasActiveContext)
        XCTAssertEqual(PlaylistManager.shared.currentAnchorTrackID, "item2")

        PlaylistManager.shared.clearActiveContext()
    }

    @MainActor
    func testMainViewControllerExpandsPast360Width() {
        let vc = MainViewController()
        let panel = StatusItemPanel(contentViewController: vc)
        vc.setBrowserVisible(true)
        let target = NSSize(width: 960, height: 690)
        panel.minSize = NSSize(width: 620, height: 440)
        panel.maxSize = NSSize(width: 1400, height: 1000)
        panel.setFrame(NSRect(x: 100, y: 100, width: target.width, height: target.height), display: false)
        vc.view.layoutSubtreeIfNeeded()

        XCTAssertGreaterThanOrEqual(vc.view.frame.width, 900.0)
        XCTAssertGreaterThanOrEqual(panel.frame.width, 900.0)
        XCTAssertGreaterThanOrEqual(vc.view.frame.height, 640.0)
    }

    @MainActor
    func testHeaderViewTitleNeverOverlapsControls() {
        for width in [CGFloat(960), CGFloat(360)] {
            let header = HeaderView(frame: NSRect(x: 0, y: 0, width: width, height: 32))
            header.layoutSubtreeIfNeeded()
            let stack = header.subviews.first { $0 is NSStackView }
            let buttons = header.subviews.compactMap { $0 as? NSButton }
            let labels = header.subviews.compactMap { $0 as? NSTextField }
            XCTAssertNotNil(stack)
            XCTAssertEqual(buttons.count, 1)
            XCTAssertEqual(labels.count, 1)
            if let left = stack, let rightBtn = buttons.first, let title = labels.first {
                XCTAssertLessThanOrEqual(left.frame.maxX + 10.0, title.frame.minX)
                XCTAssertLessThanOrEqual(title.frame.maxX + 10.0, rightBtn.frame.minX)
            }
        }
    }

    func testLocalizationManagerSwitchesAndPersistsLanguage() {
        let manager = LocalizationManager.shared
        let original = manager.currentLanguage
        defer { manager.currentLanguage = original }

        var notified = 0
        let token = NotificationCenter.default.addObserver(
            forName: LocalizationManager.didChangeNotification,
            object: nil,
            queue: nil
        ) { _ in
            notified += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        manager.currentLanguage = .en
        XCTAssertFalse(manager.isRussian)
        XCTAssertEqual(L("Playlists", "Плейлисты"), "Playlists")

        manager.currentLanguage = .ru
        XCTAssertTrue(manager.isRussian)
        XCTAssertEqual(L("Playlists", "Плейлисты"), "Плейлисты")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "Organum_appLanguage"), "ru")
        XCTAssertGreaterThanOrEqual(notified, 1)

        manager.toggleLanguage()
        XCTAssertEqual(manager.currentLanguage, .en)
    }

    @MainActor
    func testCollapsedMiniPlayerHasOrganumControlsAndNoDownloadClutter() {
        let vc = MainViewController()
        let panel = StatusItemPanel(contentViewController: vc)
        vc.setBrowserVisible(false)
        let size = vc.currentPreferredPanelSize()
        XCTAssertEqual(size.width, 360)
        XCTAssertEqual(size.height, MainViewController.compactPlayerHeight)

        panel.setFrame(NSRect(origin: .zero, size: size), display: false)
        vc.view.layoutSubtreeIfNeeded()

        let player = vc.dynamicIslandPlayer
        player.frame = NSRect(origin: .zero, size: size)
        player.layoutSubtreeIfNeeded()

        XCTAssertTrue(player.downloadButton.isHidden)
        XCTAssertTrue(player.addToPlaylistButton.isHidden)
        XCTAssertTrue(player.repeatButton.isHidden)

        let visibleCenterControls = player.controlsStack.arrangedSubviews.filter { !$0.isHidden }
        XCTAssertEqual(visibleCenterControls.count, 5)
        XCTAssertFalse(player.topRightStack.arrangedSubviews.contains(player.downloadButton))

        XCTAssertEqual(player.playPauseButton.frame.width, 32)
        XCTAssertEqual(player.playPauseButton.frame.height, 32)
        XCTAssertEqual(player.fullScreenButton.frame.width, 24)
        XCTAssertEqual(player.fullScreenButton.frame.height, 24)
        XCTAssertEqual(player.browserButton.frame.width, 24)
        XCTAssertEqual(player.browserButton.frame.height, 24)
        XCTAssertEqual(player.heroVisualContainer.frame.width, 46)
        XCTAssertEqual(player.heroVisualContainer.frame.height, 46)

        if let contextMenu = player.menu(for: NSEvent()) {
            XCTAssertGreaterThanOrEqual(contextMenu.items.count, 5)
        } else {
            XCTFail("Expected collapsed mini-player context menu")
        }
    }

    func testMusicAudioQualityDefaultsToMaximumAndPersistsSelection() {
        let key = "Organum_ytMusicAudioQuality"
        let original = UserDefaults.standard.string(forKey: key)
        defer {
            if let original = original {
                UserDefaults.standard.set(original, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(MusicAudioQuality.current, .high)
        XCTAssertEqual(MusicAudioQuality.current.rawValue, "AUDIO_QUALITY_HIGH")

        var notified = 0
        let token = NotificationCenter.default.addObserver(
            forName: MusicAudioQuality.didChangeNotification,
            object: nil,
            queue: nil
        ) { _ in
            notified += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        MusicAudioQuality.current = .medium
        XCTAssertEqual(MusicAudioQuality.current, .medium)
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "AUDIO_QUALITY_MEDIUM")
        XCTAssertGreaterThanOrEqual(notified, 1)

        MusicAudioQuality.current = .low
        XCTAssertEqual(MusicAudioQuality.current, .low)

        MusicAudioQuality.current = .high
        XCTAssertEqual(MusicAudioQuality.current, .high)
    }
}
