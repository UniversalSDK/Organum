import Foundation
import Carbon
import MediaPlayer
import XCTest
@testable import Mooziac

final class MediaKeysAndBlockerTests: XCTestCase {

    // MARK: - AppleMusicBlocker

    func testAppleMusicBlockerDefaultsAndPersistenceAndNotification() {
        let suiteName = "OrganumTests.AppleMusicBlocker.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let wsCenter = NotificationCenter()
        let blocker = AppleMusicBlocker(defaults: defaults, workspaceNotificationCenter: wsCenter)

        XCTAssertTrue(blocker.isEnabled)
        XCTAssertTrue(blocker.shouldBlock(bundleIdentifier: "com.apple.Music"))
        XCTAssertTrue(blocker.shouldBlock(bundleIdentifier: "com.apple.iTunes"))
        XCTAssertFalse(blocker.shouldBlock(bundleIdentifier: "app.mooziac.mac"))
        XCTAssertFalse(blocker.shouldBlock(bundleIdentifier: nil))
        XCTAssertFalse(blocker.shouldBlock(bundleIdentifier: ""))

        var notificationCount = 0
        let observer = NotificationCenter.default.addObserver(
            forName: AppleMusicBlocker.didChangeStateNotification,
            object: nil,
            queue: .main
        ) { _ in
            notificationCount += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        blocker.isEnabled = false
        XCTAssertFalse(blocker.isEnabled)
        XCTAssertEqual(defaults.object(forKey: AppleMusicBlocker.defaultsKey) as? Bool, false)
        XCTAssertEqual(notificationCount, 1)
        XCTAssertFalse(blocker.shouldBlock(bundleIdentifier: "com.apple.Music"))
        XCTAssertFalse(blocker.shouldBlock(bundleIdentifier: "com.apple.iTunes"))

        blocker.isEnabled = true
        XCTAssertTrue(blocker.isEnabled)
        XCTAssertEqual(notificationCount, 2)
        XCTAssertTrue(blocker.shouldBlock(bundleIdentifier: "com.apple.Music"))
    }

    // MARK: - GlobalHotKeyManager.processMediaKey

    private func makeRecordingActions() -> (
        actions: GlobalHotKeyManager.MediaKeyActions,
        events: () -> [String]
    ) {
        var log: [String] = []
        let actions = GlobalHotKeyManager.MediaKeyActions(
            toggleMusicPlayPause: { log.append("music:playPause") },
            musicNextTrack: { log.append("music:next") },
            musicPreviousTrack: { log.append("music:prev") },
            musicStartHoldSeek: { forward in log.append("music:startHoldSeek:\(forward)") },
            musicStopHoldSeek: { log.append("music:stopHoldSeek") },
            videoTogglePlayPause: { log.append("video:playPause") },
            videoSeekBy: { seconds in log.append("video:seek:\(Int(seconds))") }
        )
        return (actions, { log })
    }

    func testPlayPauseKey16DownRepeatAndUpInMusicMode() {
        let manager = GlobalHotKeyManager.shared
        let original = manager.isEnabled
        manager.isEnabled = true
        defer { manager.isEnabled = original }

        let (actions, events) = makeRecordingActions()

        XCTAssertTrue(manager.processMediaKey(keyCode: 16, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 16, keyState: 0x0A, isRepeat: true, isYouTubeMode: false, actions: actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 16, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, actions: actions))

        XCTAssertEqual(events(), ["music:playPause"])
    }

    func testNextAndPrevShortTapVsHoldSeekInMusicMode() {
        let manager = GlobalHotKeyManager.shared
        let original = manager.isEnabled
        manager.isEnabled = true
        defer { manager.isEnabled = original }

        // Short tap Next (17) -> nextTrack
        let recTap = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: recTap.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, actions: recTap.actions))
        XCTAssertEqual(recTap.events(), ["music:next"])

        // Short tap Prev (18) -> previousTrack
        let recPrevTap = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 18, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: recPrevTap.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 18, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, actions: recPrevTap.actions))
        XCTAssertEqual(recPrevTap.events(), ["music:prev"])

        // Hold Next (17) triggered via repeat (>= 0.24s) -> startHoldSeek(true) then stopHoldSeek on up
        let recHold = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, now: 100.0, actions: recHold.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0A, isRepeat: true, isYouTubeMode: false, now: 100.30, actions: recHold.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, now: 100.40, actions: recHold.actions))
        XCTAssertEqual(recHold.events(), ["music:startHoldSeek:true", "music:stopHoldSeek"])
    }

    func testFast19AndRewind20MediaKeysInMusicMode() {
        let manager = GlobalHotKeyManager.shared
        let original = manager.isEnabled
        manager.isEnabled = true
        defer { manager.isEnabled = original }

        // Short tap MacBook F9 (19 = NX_KEYTYPE_FAST) -> nextTrack (NEVER seeks)
        let recFastTap = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, now: 200.0, actions: recFastTap.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, now: 200.12, actions: recFastTap.actions))
        XCTAssertEqual(recFastTap.events(), ["music:next"])

        // Short tap MacBook F7 (20 = NX_KEYTYPE_REWIND) -> previousTrack (NEVER seeks)
        let recRewindTap = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 20, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, now: 210.0, actions: recRewindTap.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 20, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, now: 210.12, actions: recRewindTap.actions))
        XCTAssertEqual(recRewindTap.events(), ["music:prev"])

        // Premature key-repeat before 0.24s must NOT accidentally trigger hold-seek
        let recPrematureRepeat = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, now: 220.0, actions: recPrematureRepeat.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0A, isRepeat: true, isYouTubeMode: false, now: 220.10, actions: recPrematureRepeat.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, now: 220.18, actions: recPrematureRepeat.actions))
        XCTAssertEqual(recPrematureRepeat.events(), ["music:next"])

        // Hold MacBook F9 (19) >= 0.24s -> startHoldSeek(true) then stopHoldSeek on release (NEVER skips)
        let recFastHold = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, now: 230.0, actions: recFastHold.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0A, isRepeat: true, isYouTubeMode: false, now: 230.30, actions: recFastHold.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, now: 230.60, actions: recFastHold.actions))
        XCTAssertEqual(recFastHold.events(), ["music:startHoldSeek:true", "music:stopHoldSeek"])

        // Hold MacBook F7 (20) >= 0.24s -> startHoldSeek(false) then stopHoldSeek on release (NEVER skips)
        let recRewindHold = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 20, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, now: 240.0, actions: recRewindHold.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 20, keyState: 0x0A, isRepeat: true, isYouTubeMode: false, now: 240.30, actions: recRewindHold.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 20, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, now: 240.60, actions: recRewindHold.actions))
        XCTAssertEqual(recRewindHold.events(), ["music:startHoldSeek:false", "music:stopHoldSeek"])
    }

    func testMediaKeysInYouTubeVideoMode() {
        let manager = GlobalHotKeyManager.shared
        let original = manager.isEnabled
        manager.isEnabled = true
        defer { manager.isEnabled = original }

        let rec = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 16, keyState: 0x0A, isRepeat: false, isYouTubeMode: true, actions: rec.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 16, keyState: 0x0B, isRepeat: false, isYouTubeMode: true, actions: rec.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0A, isRepeat: false, isYouTubeMode: true, actions: rec.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0B, isRepeat: false, isYouTubeMode: true, actions: rec.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 18, keyState: 0x0A, isRepeat: false, isYouTubeMode: true, actions: rec.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 18, keyState: 0x0B, isRepeat: false, isYouTubeMode: true, actions: rec.actions))

        XCTAssertEqual(rec.events(), ["video:playPause", "video:seek:10", "video:seek:-10"])
    }

    func testNonMediaKeyAndDisabledManagerReturnFalse() {
        let manager = GlobalHotKeyManager.shared
        let original = manager.isEnabled
        defer { manager.isEnabled = original }

        let rec = makeRecordingActions()
        manager.isEnabled = true
        XCTAssertFalse(manager.processMediaKey(keyCode: 0, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: rec.actions))

        manager.isEnabled = false
        XCTAssertFalse(manager.processMediaKey(keyCode: 16, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: rec.actions))
        XCTAssertFalse(manager.processMediaKey(keyCode: 17, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: rec.actions))
        XCTAssertTrue(rec.events().isEmpty)
    }

    func testSpacebarRepeatIgnoredAndPlayPauseTimestampDeduplication() {
        var spaceOverlay = ""
        let firstSpace = KeyboardCommandHandler.handle(keyCode: 49, modifierFlags: [], isRepeat: false) { text in
            spaceOverlay = text
        }
        XCTAssertTrue(firstSpace)
        XCTAssertFalse(spaceOverlay.isEmpty)

        var repeatOverlay = ""
        let repeatSpace = KeyboardCommandHandler.handle(keyCode: 49, modifierFlags: [], isRepeat: true) { text in
            repeatOverlay = text
        }
        XCTAssertTrue(repeatSpace)
        XCTAssertTrue(repeatOverlay.isEmpty)

        let manager = GlobalHotKeyManager.shared
        let original = manager.isEnabled
        manager.isEnabled = true
        defer { manager.isEnabled = original }

        let rec = makeRecordingActions()
        _ = manager.processMediaKey(keyCode: 16, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: rec.actions)
        let stamped = manager.lastHardwareMediaKeyTimestamp
        XCTAssertGreaterThan(stamped, 0)
        // Expired window never suppresses regardless of Accessibility trust
        XCTAssertFalse(manager.shouldSuppressRemoteCommand(within: 0.35, now: stamped + 1.0))
    }

    @MainActor
    func testMiniPlayerLibraryButtonAndDirectTabSwitching() {
        let vc = MainViewController()
        let panel = StatusItemPanel(contentViewController: vc)
        vc.setBrowserVisible(false)
        let size = vc.currentPreferredPanelSize()
        panel.setFrame(NSRect(origin: .zero, size: size), display: false)
        vc.view.layoutSubtreeIfNeeded()

        let player = vc.dynamicIslandPlayer
        player.frame = NSRect(origin: .zero, size: size)
        player.layoutSubtreeIfNeeded()

        XCTAssertFalse(player.libraryButton.isHidden)
        XCTAssertTrue(player.topRightStack.arrangedSubviews.contains(player.libraryButton))
        XCTAssertEqual(player.libraryButton.frame.width, 24)
        XCTAssertEqual(player.libraryButton.frame.height, 24)

        player.expandLibrary(tab: .likedSongs)
        XCTAssertTrue(player.isSettingsExpanded)
        XCTAssertEqual(player.activeSettingsMode, .playlist)
        XCTAssertEqual(player.activeLibraryTab, .likedSongs)

        player.expandLibrary(tab: .history)
        XCTAssertTrue(player.isSettingsExpanded)
        XCTAssertEqual(player.activeSettingsMode, .playlist)
        XCTAssertEqual(player.activeLibraryTab, .history)
    }

    // MARK: - Launch & Wake Autoplay Suppression

    func testAutoPlayOnLaunchDefaultsToFalseAndPersists() {
        let key = NowPlayingManager.autoPlayOnLaunchDefaultsKey
        let previousValue = UserDefaults.standard.object(forKey: key)
        defer {
            if let previousValue {
                UserDefaults.standard.set(previousValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(NowPlayingManager.shared.isAutoPlayOnLaunchEnabled)

        NowPlayingManager.shared.isAutoPlayOnLaunchEnabled = true
        XCTAssertTrue(NowPlayingManager.shared.isAutoPlayOnLaunchEnabled)

        NowPlayingManager.shared.isAutoPlayOnLaunchEnabled = false
        XCTAssertFalse(NowPlayingManager.shared.isAutoPlayOnLaunchEnabled)
    }

    func testWakeSuppressionWindowAndClearWakeSuppression() {
        let npm = NowPlayingManager.shared
        let prevWakePref = UserDefaults.standard.object(forKey: "YTM_preventAutoplayOnWake")
        let prevSleep = npm.isSystemSleeping
        let prevLock = npm.isScreenLocked
        let prevWakeTs = npm.lastWakeUnlockTimestamp
        let prevWindow = npm.wakeSuppressionWindowSeconds
        defer {
            if let prevWakePref {
                UserDefaults.standard.set(prevWakePref, forKey: "YTM_preventAutoplayOnWake")
            } else {
                UserDefaults.standard.removeObject(forKey: "YTM_preventAutoplayOnWake")
            }
            npm.isSystemSleeping = prevSleep
            npm.isScreenLocked = prevLock
            npm.lastWakeUnlockTimestamp = prevWakeTs
            npm.wakeSuppressionWindowSeconds = prevWindow
            npm.clearWakeSuppression()
            npm.lastWakeUnlockTimestamp = prevWakeTs
        }

        npm.isPreventAutoplayOnWakeEnabled = true
        npm.wakeSuppressionWindowSeconds = 10.0
        npm.isSystemSleeping = false
        npm.isScreenLocked = false
        npm.lastWakeUnlockTimestamp = 0

        XCTAssertFalse(npm.isWithinWakeSuppressionWindow(now: 1000.0))

        npm.isSystemSleeping = true
        XCTAssertTrue(npm.isWithinWakeSuppressionWindow(now: 1000.0))
        npm.isSystemSleeping = false

        npm.isScreenLocked = true
        XCTAssertTrue(npm.isWithinWakeSuppressionWindow(now: 1000.0))
        npm.isScreenLocked = false

        npm.lastWakeUnlockTimestamp = 1000.0
        XCTAssertTrue(npm.isWithinWakeSuppressionWindow(now: 1004.5))
        XCTAssertTrue(npm.isWithinWakeSuppressionWindow(now: 1009.9))
        XCTAssertFalse(npm.isWithinWakeSuppressionWindow(now: 1010.0))
        XCTAssertFalse(npm.isWithinWakeSuppressionWindow(now: 1015.0))

        npm.isPreventAutoplayOnWakeEnabled = false
        XCTAssertFalse(npm.isWithinWakeSuppressionWindow(now: 1002.0))

        npm.isPreventAutoplayOnWakeEnabled = true
        XCTAssertTrue(npm.isWithinWakeSuppressionWindow(now: 1002.0))
        npm.clearWakeSuppression()
        XCTAssertEqual(npm.lastWakeUnlockTimestamp, 0)
        XCTAssertFalse(npm.isWithinWakeSuppressionWindow(now: 1002.0))
    }

    // MARK: - v1.4.4 Regressions (Hotkeys, Track Pill, Now Playing Ownership)

    func testCarbonHotKeysDoNotRegisterCmdShiftShortcuts() {
        let shortcuts = GlobalHotKeyManager.registeredCarbonShortcutModifiers
        XCTAssertEqual(shortcuts.count, 5)
        let forbiddenCmdShift = UInt32(cmdKey | shiftKey)
        let expectedCtrlOpt = UInt32(controlKey | optionKey)
        for (_, flags, _) in shortcuts {
            XCTAssertNotEqual(flags, forbiddenCmdShift)
            XCTAssertEqual(flags, expectedCtrlOpt)
        }
    }

    func testMenuBarTrackPillDefaultsAndFormatting() {
        let key = StatusItemManager.menuBarTrackPillDefaultsKey
        let prev = UserDefaults.standard.object(forKey: key)
        defer {
            if let prev {
                UserDefaults.standard.set(prev, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? Bool ?? true, true)

        XCTAssertEqual(
            MenuBarTrackCapsuleView.formattedTrackText(title: "Once Upon a Time", artist: "Austin Farwell"),
            "Once Upon a Time"
        )
        XCTAssertEqual(
            MenuBarTrackCapsuleView.formattedTrackText(title: "Once Upon a Time", artist: "Austin Farwell", includeArtist: true),
            "Once Upon a Time — Austin Farwell"
        )
        XCTAssertEqual(
            MenuBarTrackCapsuleView.formattedTrackText(title: "  Solo Track  ", artist: " "),
            "Solo Track"
        )

        let capsule = MenuBarTrackCapsuleView(frame: NSRect(x: 0, y: 0, width: 120, height: 20))
        capsule.update(title: "Once Upon a Time", artist: "Austin Farwell", isPlaying: true, artwork: nil)
        XCTAssertGreaterThanOrEqual(capsule.preferredWidth, 76.0)
        XCTAssertLessThanOrEqual(capsule.preferredWidth, 136.0)
        XCTAssertNil(capsule.hitTest(NSPoint(x: 10, y: 10)))
        capsule.stopAnimations()
    }

    func testSystemNowPlayingOwnershipDisablesNativeCenterOnlineAndEnablesOffline() {
        let npm = NowPlayingManager.shared
        let prevMode = npm.engineMode
        defer {
            npm.engineMode = prevMode
            npm.syncSystemNowPlayingOwnership()
        }

        npm.engineMode = .online
        npm.syncSystemNowPlayingOwnership()
        XCTAssertFalse(MPRemoteCommandCenter.shared().playCommand.isEnabled)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)

        npm.engineMode = .offline
        npm.syncSystemNowPlayingOwnership()
        XCTAssertTrue(MPRemoteCommandCenter.shared().playCommand.isEnabled)
    }

    func testStatusItemDoubleClickDetection() {
        XCTAssertFalse(StatusItemManager.isDoubleClick(clickCount: 1, elapsedSincePreviousClick: 1.0))
        XCTAssertTrue(StatusItemManager.isDoubleClick(clickCount: 2, elapsedSincePreviousClick: 0.5))
        XCTAssertTrue(StatusItemManager.isDoubleClick(clickCount: 1, elapsedSincePreviousClick: 0.20))
        XCTAssertFalse(StatusItemManager.isDoubleClick(clickCount: 1, elapsedSincePreviousClick: 0.45))
    }

    func testMenuBarPillRendersStaticRetinaBitmapWithoutSubviews() throws {
        let dumpDir = ProcessInfo.processInfo.environment["ORGANUM_DUMP_PILL_DIR"]
        for isDark in [true, false] {
            for isPlaying in [true, false] {
                let rendered = MenuBarTrackCapsuleView.renderPillImage(
                    title: "Once Upon a Time",
                    artist: "Austin Farwell",
                    isPlaying: isPlaying,
                    artwork: nil,
                    isDark: isDark
                )
                XCTAssertGreaterThanOrEqual(rendered.width, MenuBarTrackCapsuleView.minWidth)
                XCTAssertLessThanOrEqual(rendered.width, MenuBarTrackCapsuleView.maxWidth)
                XCTAssertFalse(rendered.image.isTemplate)
                XCTAssertEqual(rendered.image.size.width, rendered.width, accuracy: 0.1)
                XCTAssertEqual(rendered.image.size.height, 22.0, accuracy: 0.1)
                let bitmapRep = try XCTUnwrap(rendered.image.representations.first as? NSBitmapImageRep)
                XCTAssertEqual(bitmapRep.pixelsWide, Int(ceil(rendered.width)) * 2)
                XCTAssertEqual(bitmapRep.pixelsHigh, 44)

                // Verify capsule fits strictly inside the bitmap with no 2x double-scaling or clipping:
                // 1. Corners outside the rounded 20pt capsule (and 1pt top/bottom margin) must be transparent.
                XCTAssertEqual(bitmapRep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1.0, 0.0, accuracy: 0.01)
                XCTAssertEqual(bitmapRep.colorAt(x: bitmapRep.pixelsWide - 1, y: 0)?.alphaComponent ?? 1.0, 0.0, accuracy: 0.01)
                XCTAssertEqual(bitmapRep.colorAt(x: 0, y: bitmapRep.pixelsHigh - 1)?.alphaComponent ?? 1.0, 0.0, accuracy: 0.01)
                XCTAssertEqual(bitmapRep.colorAt(x: bitmapRep.pixelsWide - 1, y: bitmapRep.pixelsHigh - 1)?.alphaComponent ?? 1.0, 0.0, accuracy: 0.01)
                // 2. Center inside the capsule body and right cap must be non-transparent.
                XCTAssertGreaterThan(bitmapRep.colorAt(x: bitmapRep.pixelsWide / 2, y: bitmapRep.pixelsHigh / 2)?.alphaComponent ?? 0.0, 0.05)
                XCTAssertGreaterThan(bitmapRep.colorAt(x: bitmapRep.pixelsWide - 6, y: bitmapRep.pixelsHigh / 2)?.alphaComponent ?? 0.0, 0.05)
                // 3. Equalizer area on the right (x ≈ width - 8pt -> pixelsWide - 16) must contain visible bar pixels when playing.
                if isPlaying {
                    let eqCenterX = bitmapRep.pixelsWide - 17
                    let eqColor = bitmapRep.colorAt(x: eqCenterX, y: bitmapRep.pixelsHigh / 2)
                    XCTAssertNotNil(eqColor)
                    XCTAssertGreaterThan(eqColor?.alphaComponent ?? 0.0, 0.5)
                }

                if let dumpDir, (isDark || isPlaying) {
                    let modeStr = isDark ? "dark" : "light"
                    let playStr = isPlaying ? "playing" : "paused"
                    if !(modeStr == "light" && playStr == "paused"),
                       let pngData = bitmapRep.representation(using: .png, properties: [:]) {
                        let outURL = URL(fileURLWithPath: dumpDir)
                            .appendingPathComponent("pill_\(modeStr)_\(playStr).png")
                        try pngData.write(to: outURL)
                    }
                }
            }
        }
    }

    func testAppArtworkHelperBlurredCacheIsBoundedAndDownsamplesPillArt() {
        let helper = AppArtworkHelper.shared
        XCTAssertEqual(helper.blurredArtworkCache.countLimit, 8)
        XCTAssertEqual(helper.blurredArtworkCache.totalCostLimit, 6 * 1024 * 1024)

        let sourceImg = NSImage(size: NSSize(width: 400, height: 400), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        if let tiff = sourceImg.tiffRepresentation,
           let downsampled = helper.downsample(data: tiff, targetSize: 20),
           let cg = downsampled.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            XCTAssertLessThanOrEqual(cg.width, 40)
            XCTAssertLessThanOrEqual(cg.height, 40)
        } else {
            XCTFail("Expected pill downsample to succeed")
        }
    }

    func testHoldSeekOverlayFormattingAndReactiveButtonHoldProperties() {
        XCTAssertEqual(
            NowPlayingManager.formatHoldSeekOverlay(forward: true, currentTime: 85, duration: 220),
            "⏩ 1:25 / 3:40"
        )
        XCTAssertEqual(
            NowPlayingManager.formatHoldSeekOverlay(forward: false, currentTime: 45, duration: 220),
            "⏪ 0:45 / 3:40"
        )
        XCTAssertEqual(
            NowPlayingManager.formatHoldSeekOverlay(forward: true, currentTime: -5, duration: 0),
            "⏩ +5s"
        )
        XCTAssertEqual(
            NowPlayingManager.formatHoldSeekOverlay(forward: false, currentTime: 0, duration: 0),
            "⏪ -5s"
        )

        let btn = ReactiveIconButton(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        XCTAssertEqual(btn.holdDelay, 0.34, accuracy: 0.001)
        var started = false
        var ended = false
        btn.onHoldStart = { started = true }
        btn.onHoldEnd = { ended = true }
        btn.onHoldStart?()
        btn.onHoldEnd?()
        XCTAssertTrue(started)
        XCTAssertTrue(ended)
    }

    func testExpandedPlayerBarHoldSeekScriptAndBridgeMessages() {
        let js = YTMWebViewContainer.expandedPlayerHoldSeekJS
        XCTAssertTrue(js.contains("__mooziacPlayerBarHoldSeekBound"))
        XCTAssertTrue(js.contains("ytmusic-player-bar .next-button"))
        XCTAssertTrue(js.contains("startHoldSeek"))
        XCTAssertTrue(js.contains("stopHoldSeek"))
        XCTAssertTrue(js.contains("suppressSkipClickUntil"))
        XCTAssertTrue(js.contains("composedPath"))

        let npm = NowPlayingManager.shared
        var log: [String] = []
        XCTAssertTrue(npm.handleHoldSeekMessage(
            event: "startHoldSeek",
            forward: true,
            onStart: { log.append("start:\($0)") },
            onStop: { log.append("stop") }
        ))
        XCTAssertTrue(npm.handleHoldSeekMessage(
            event: "startHoldSeek",
            forward: false,
            onStart: { log.append("start:\($0)") },
            onStop: { log.append("stop") }
        ))
        XCTAssertTrue(npm.handleHoldSeekMessage(
            event: "stopHoldSeek",
            forward: false,
            onStart: { log.append("start:\($0)") },
            onStop: { log.append("stop") }
        ))
        XCTAssertFalse(npm.handleHoldSeekMessage(event: "other", forward: true))
        XCTAssertEqual(log, ["start:true", "start:false", "stop"])
    }
}
