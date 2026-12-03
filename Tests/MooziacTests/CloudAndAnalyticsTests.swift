import XCTest
@testable import Mooziac

final class CloudAndAnalyticsTests: XCTestCase {
    private var suiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "pro.33rd.organum.tests.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
        testDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        if let suiteName = suiteName {
            testDefaults.removePersistentDomain(forName: suiteName)
        }
        testDefaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - UpdateManager Manifest & Endpoints

    func testUpdateManagerUsesOrganumCloudEndpoints() {
        let mgr = UpdateManager(defaults: testDefaults)
        XCTAssertEqual(mgr.primaryManifestURL, "https://organum.33rd.pro/api/latest.json")
        XCTAssertEqual(mgr.fallbackManifestURL, "https://github.com/UniversalSDK/Organum/releases/latest/download/latest.json")
        XCTAssertEqual(mgr.repositoryOwner, "UniversalSDK")
        XCTAssertEqual(mgr.repositoryName, "Organum")
        XCTAssertFalse(mgr.primaryManifestURL.contains("mooziac.pages.dev"))
        XCTAssertFalse(mgr.fallbackManifestURL.contains("shirkeharsh"))
    }

    func testParseOrganumLatestJSONManifest() throws {
        let json = """
        {
          "version": "1.4.0",
          "build": 40,
          "releaseDate": "2026-12-03T15:00:00Z",
          "downloadUrl": "https://organum.33rd.pro/Organum.dmg",
          "zipUrl": "https://organum.33rd.pro/Organum.zip",
          "githubDownloadUrl": "https://github.com/UniversalSDK/Organum/releases/download/v1.4.0/Organum.dmg",
          "githubZipUrl": "https://github.com/UniversalSDK/Organum/releases/download/v1.4.0/Organum.zip",
          "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
          "zipSha256": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
          "releaseNotes": "- 20 languages\\n- Cloud auto-updates",
          "minOS": "13.0"
        }
        """.data(using: .utf8)!

        let mgr = UpdateManager(defaults: testDefaults)
        let release = try XCTUnwrap(mgr.parseManifest(data: json))

        XCTAssertEqual(release.version, "1.4.0")
        XCTAssertEqual(release.build, 40)
        XCTAssertEqual(release.preferredDmgURL?.absoluteString, "https://organum.33rd.pro/Organum.dmg")
        XCTAssertEqual(release.preferredZipURL?.absoluteString, "https://organum.33rd.pro/Organum.zip")
        XCTAssertEqual(release.sha256, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        XCTAssertEqual(release.zipSha256, "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
        XCTAssertEqual(release.minOS, "13.0")
        XCTAssertTrue(release.releaseNotes.contains("20 languages"))
    }

    func testParseGitHubReleaseFallbackManifest() throws {
        let json = """
        {
          "tag_name": "v1.4.1",
          "body": "Bug fixes",
          "html_url": "https://github.com/UniversalSDK/Organum/releases/tag/v1.4.1",
          "assets": [
            {
              "name": "Organum.dmg",
              "browser_download_url": "https://github.com/UniversalSDK/Organum/releases/download/v1.4.1/Organum.dmg"
            },
            {
              "name": "Organum.zip",
              "browser_download_url": "https://github.com/UniversalSDK/Organum/releases/download/v1.4.1/Organum.zip"
            }
          ]
        }
        """.data(using: .utf8)!

        let mgr = UpdateManager(defaults: testDefaults)
        let release = try XCTUnwrap(mgr.parseManifest(data: json))

        XCTAssertEqual(release.version, "v1.4.1")
        XCTAssertEqual(release.preferredZipURL?.absoluteString, "https://github.com/UniversalSDK/Organum/releases/download/v1.4.1/Organum.zip")
        XCTAssertEqual(release.preferredDmgURL?.absoluteString, "https://github.com/UniversalSDK/Organum/releases/download/v1.4.1/Organum.dmg")
        XCTAssertEqual(release.preferredWebURL?.absoluteString, "https://github.com/UniversalSDK/Organum/releases/tag/v1.4.1")
    }

    func testRejectsNotFoundAndMalformedManifests() {
        let mgr = UpdateManager(defaults: testDefaults)
        let notFound = "{\"message\": \"Not Found\"}".data(using: .utf8)!
        let malformed = "{not valid json".data(using: .utf8)!

        XCTAssertNil(mgr.parseManifest(data: notFound))
        XCTAssertNil(mgr.parseManifest(data: malformed))
    }

    // MARK: - Version Comparison, Build Tie-Break & 12h Throttling

    func testSemanticVersionComparison() {
        let mgr = UpdateManager(defaults: testDefaults)
        XCTAssertTrue(mgr.isVersion("v1.4.0", newerThan: "1.3.5-organum"))
        XCTAssertTrue(mgr.isVersion("1.4.0", newerThan: "1.2.7"))
        XCTAssertTrue(mgr.isVersion("1.4.1", newerThan: "1.4.0"))
        XCTAssertTrue(mgr.isVersion("2.0", newerThan: "1.9.9"))

        XCTAssertFalse(mgr.isVersion("1.4.0", newerThan: "1.4.0"))
        XCTAssertFalse(mgr.isVersion("v1.4.0", newerThan: "1.4.0"))
        XCTAssertFalse(mgr.isVersion("1.3.9", newerThan: "1.4.0"))
    }

    func testBuildTieBreakerAndOSCompatibility() {
        let mgr = UpdateManager(defaults: testDefaults)
        let sameVerHigherBuild = UpdateManager.ReleaseInfo(version: "1.4.0", build: 41, minOS: "13.0")
        let sameVerEqualBuild = UpdateManager.ReleaseInfo(version: "1.4.0", build: 40, minOS: "13.0")

        XCTAssertTrue(mgr.isReleaseNewer(sameVerHigherBuild, currentVersion: "1.4.0", currentBuild: 40))
        XCTAssertFalse(mgr.isReleaseNewer(sameVerEqualBuild, currentVersion: "1.4.0", currentBuild: 40))

        let os13 = OperatingSystemVersion(majorVersion: 13, minorVersion: 0, patchVersion: 0)
        XCTAssertTrue(mgr.isOSCompatible(minOS: "13.0", currentOS: os13))
        XCTAssertFalse(mgr.isOSCompatible(minOS: "14.0", currentOS: os13))
        XCTAssertTrue(mgr.isOSCompatible(minOS: nil, currentOS: os13))
    }

    func testTwelveHourBackgroundThrottle() {
        let mgr = UpdateManager(defaults: testDefaults)
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertTrue(mgr.shouldRunBackgroundCheck(now: baseDate))

        testDefaults.set(baseDate.timeIntervalSince1970, forKey: UpdateManager.lastCheckDefaultsKey)
        XCTAssertFalse(mgr.shouldRunBackgroundCheck(now: baseDate.addingTimeInterval(6 * 3600)))
        XCTAssertFalse(mgr.shouldRunBackgroundCheck(now: baseDate.addingTimeInterval(12 * 3600 - 1)))
        XCTAssertTrue(mgr.shouldRunBackgroundCheck(now: baseDate.addingTimeInterval(12 * 3600)))

        mgr.isAutoCheckEnabled = false
        XCTAssertFalse(mgr.shouldRunBackgroundCheck(now: baseDate.addingTimeInterval(48 * 3600)))
    }

    func testInstallTargetResolvesToOrganumAppNeverMooziacApp() {
        let mgr = UpdateManager(defaults: testDefaults)
        let target = mgr.resolveInstallTargetPath()
        XCTAssertTrue(target.hasSuffix("/Organum.app"), "Expected Organum.app path, got \(target)")
        XCTAssertFalse(target.hasSuffix("/Mooziac.app"))
    }

    func testComputeSHA256MatchesExpectedDigest() throws {
        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("organum_sha_\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmpFile) }
        try Data("organum-release-test".utf8).write(to: tmpFile)

        let digest = UpdateManager.computeSHA256(url: tmpFile)
        // printf 'organum-release-test' | shasum -a 256
        XCTAssertEqual(digest.count, 64)
        XCTAssertEqual(digest, "c48d3f43ad212c5c14d39861c8a498fc94c9c238241da1681a413b01de632acf")
    }

    // MARK: - AnalyticsManager GA4 Telemetry

    func testAnalyticsSecretLoadedFromEnvironmentAndSafeWhenUnconfigured() {
        let unconfigured = AnalyticsManager(defaults: testDefaults, environment: [:])
        XCTAssertEqual(unconfigured.measurementId, "G-1GQK716KT2")
        XCTAssertFalse(unconfigured.isConfigured)
        XCTAssertNil(unconfigured.buildEndpointURL())

        let configured = AnalyticsManager(
            defaults: testDefaults,
            environment: ["ORGANUM_GA4_SECRET": "env-secret-value"]
        )
        XCTAssertTrue(configured.isConfigured)
        XCTAssertEqual(configured.apiSecret, "env-secret-value")
        XCTAssertNotNil(configured.buildEndpointURL())
    }

    func testClientIdPersistenceAndOptOut() {
        let analytics = AnalyticsManager(
            defaults: testDefaults,
            measurementId: "G-1GQK716KT2",
            apiSecret: "test-secret"
        )
        let firstId = analytics.clientId
        XCTAssertNotNil(UUID(uuidString: firstId))
        XCTAssertEqual(testDefaults.string(forKey: "Organum_gaClientId"), firstId)

        let secondInstance = AnalyticsManager(
            defaults: testDefaults,
            measurementId: "G-1GQK716KT2",
            apiSecret: "test-secret"
        )
        XCTAssertEqual(secondInstance.clientId, firstId)

        XCTAssertFalse(analytics.isOptedOut)
        XCTAssertTrue(analytics.isEnabled)
        analytics.isOptedOut = true
        XCTAssertTrue(testDefaults.bool(forKey: "Organum_analyticsOptOut"))
        XCTAssertFalse(analytics.isEnabled)
    }

    func testGA4EndpointAndPayloadFormationWithoutPII() throws {
        let analytics = AnalyticsManager(
            defaults: testDefaults,
            measurementId: "G-1GQK716KT2",
            apiSecret: "test-secret"
        )

        let endpoint = try XCTUnwrap(analytics.buildEndpointURL())
        XCTAssertEqual(endpoint.host, "www.google-analytics.com")
        XCTAssertEqual(endpoint.path, "/mp/collect")
        XCTAssertTrue(endpoint.query?.contains("measurement_id=G-1GQK716KT2") == true)
        XCTAssertTrue(endpoint.query?.contains("api_secret=test-secret") == true)

        let payloadData = try XCTUnwrap(
            analytics.buildPayloadData(
                eventName: "track_play",
                parameters: [
                    "mode": "online",
                    "has_video": false,
                    // Attempt to inject PII; must be stripped cleanly
                    "title": "Secret Song Title",
                    "artist": "Secret Artist",
                    "url": "https://music.youtube.com/watch?v=123",
                    "video_id": "dQw4w9WgXcQ",
                    "email": "user@example.com"
                ],
                localeCode: "uk",
                appVersion: "1.4.0"
            )
        )

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: payloadData) as? [String: Any])
        XCTAssertEqual(json["client_id"] as? String, analytics.clientId)
        XCTAssertEqual(json["non_personalized_ads"] as? Bool, true)

        let events = try XCTUnwrap(json["events"] as? [[String: Any]])
        XCTAssertEqual(events.count, 1)
        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(event["name"] as? String, "track_play")

        let params = try XCTUnwrap(event["params"] as? [String: Any])
        XCTAssertEqual(params["mode"] as? String, "online")
        XCTAssertEqual(params["has_video"] as? String, "false")
        XCTAssertEqual(params["app_name"] as? String, "Organum")
        XCTAssertEqual(params["app_version"] as? String, "1.4.0")
        XCTAssertEqual(params["locale"] as? String, "uk")
        XCTAssertNotNil(params["session_id"])
        XCTAssertNotNil(params["engagement_time_msec"])

        // Verify strict PII stripping
        XCTAssertNil(params["title"])
        XCTAssertNil(params["artist"])
        XCTAssertNil(params["url"])
        XCTAssertNil(params["video_id"])
        XCTAssertNil(params["email"])
    }

    func testAnalyticsEventsDispatchAndRespectOptOut() throws {
        var capturedRequests: [URLRequest] = []
        let lock = NSLock()

        let analytics = AnalyticsManager(
            defaults: testDefaults,
            measurementId: "G-1GQK716KT2",
            apiSecret: "test-secret",
            transport: { req in
                lock.lock()
                capturedRequests.append(req)
                lock.unlock()
            }
        )

        analytics.trackAppLaunch(theme: .adaptive, audioQuality: .high, language: .en)
        analytics.trackPlay(mode: .online, hasVideo: false)
        analytics.trackPlay(mode: .offline, hasVideo: false)
        analytics.trackAudioQualityChange(.medium)
        analytics.trackThemeChange(.glassMode)
        analytics.trackLanguageChange("ru", source: "settings_panel")
        analytics.trackUpdateCheck(userInitiated: true, result: "up_to_date")
        analytics.flushPendingEventsForTesting()

        XCTAssertEqual(capturedRequests.count, 7)

        let eventNames: [String] = try capturedRequests.map { req in
            let body = try XCTUnwrap(req.httpBody)
            let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let events = try XCTUnwrap(obj["events"] as? [[String: Any]])
            return try XCTUnwrap(events.first?["name"] as? String)
        }
        XCTAssertEqual(eventNames, [
            "app_launch",
            "track_play",
            "track_play",
            "audio_quality_change",
            "theme_change",
            "language_change",
            "update_check"
        ])

        // Opt-out suppresses all subsequent dispatches
        analytics.isOptedOut = true
        analytics.trackAppLaunch()
        analytics.trackPlay(mode: .offline)
        analytics.flushPendingEventsForTesting()

        XCTAssertEqual(capturedRequests.count, 7)
    }

    func testPlaybackObserverTracksAndDeduplicatesOnlineOfflinePlaysWithoutPII() throws {
        let originalState = NowPlayingManager.shared.currentState
        let originalMode = NowPlayingManager.shared.engineMode
        defer {
            NowPlayingManager.shared.currentState = originalState
            NowPlayingManager.shared.engineMode = originalMode
        }

        var capturedRequests: [URLRequest] = []
        let lock = NSLock()
        let analytics = AnalyticsManager(
            defaults: testDefaults,
            measurementId: "G-1GQK716KT2",
            apiSecret: "test-secret",
            transport: { req in
                lock.lock()
                capturedRequests.append(req)
                lock.unlock()
            }
        )

        analytics.startPlaybackObserving()
        defer { analytics.stopPlaybackObserving() }

        // 1. Online track starts playing -> logs 1 event
        NowPlayingManager.shared.engineMode = .online
        NowPlayingManager.shared.currentState = PlaybackState(
            title: "Private Song Title",
            artist: "Private Artist",
            isPlaying: true,
            videoId: "abc123",
            trackID: "abc123",
            hasVideo: false
        )
        NotificationCenter.default.post(name: NSNotification.Name("Mooziac_PlaybackStateChanged"), object: nil)

        // 2. Same track progress/resume tick -> deduplicated
        NotificationCenter.default.post(name: NSNotification.Name("Mooziac_PlaybackStateChanged"), object: nil)

        // 3. Switch to offline track -> logs 2nd event with mode=offline
        NowPlayingManager.shared.engineMode = .offline
        NowPlayingManager.shared.currentState = PlaybackState(
            title: "Local Track",
            artist: "Offline Artist",
            isPlaying: true,
            trackID: "local-1",
            hasVideo: false
        )
        NotificationCenter.default.post(name: NSNotification.Name("Mooziac_PlaybackStateChanged"), object: nil)
        analytics.flushPendingEventsForTesting()

        XCTAssertEqual(capturedRequests.count, 2)
        let firstBody = try XCTUnwrap(String(data: try XCTUnwrap(capturedRequests[0].httpBody), encoding: .utf8))
        let secondBody = try XCTUnwrap(String(data: try XCTUnwrap(capturedRequests[1].httpBody), encoding: .utf8))
        XCTAssertTrue(firstBody.contains("\"mode\":\"online\""))
        XCTAssertTrue(secondBody.contains("\"mode\":\"offline\""))
        XCTAssertFalse(firstBody.contains("Private Song Title"))
        XCTAssertFalse(firstBody.contains("Private Artist"))
        XCTAssertFalse(secondBody.contains("Local Track"))
    }
}
