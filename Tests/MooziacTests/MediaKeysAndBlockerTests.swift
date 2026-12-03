import Foundation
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

        // Hold Next (17) triggered via repeat -> startHoldSeek(true) then stopHoldSeek on up
        let recHold = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: recHold.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0A, isRepeat: true, isYouTubeMode: false, actions: recHold.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 17, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, actions: recHold.actions))
        XCTAssertEqual(recHold.events(), ["music:startHoldSeek:true", "music:stopHoldSeek"])
    }

    func testFast19AndRewind20MediaKeysInMusicMode() {
        let manager = GlobalHotKeyManager.shared
        let original = manager.isEnabled
        manager.isEnabled = true
        defer { manager.isEnabled = original }

        let recFast = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: recFast.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 19, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, actions: recFast.actions))
        XCTAssertEqual(recFast.events(), ["music:startHoldSeek:true", "music:stopHoldSeek"])

        let recRewind = makeRecordingActions()
        XCTAssertTrue(manager.processMediaKey(keyCode: 20, keyState: 0x0A, isRepeat: false, isYouTubeMode: false, actions: recRewind.actions))
        XCTAssertTrue(manager.processMediaKey(keyCode: 20, keyState: 0x0B, isRepeat: false, isYouTubeMode: false, actions: recRewind.actions))
        XCTAssertEqual(recRewind.events(), ["music:startHoldSeek:false", "music:stopHoldSeek"])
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
}
