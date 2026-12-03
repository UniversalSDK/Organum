import Foundation
import Darwin

/// Privacy-first, non-blocking Google Analytics 4 Measurement Protocol client for Organum.
/// Sends anonymous telemetry strictly without PII (no track titles, artists, URLs, or account info).
public final class AnalyticsManager {
    public static let shared = AnalyticsManager()

    public static let defaultMeasurementID = "G-1GQK716KT2"
    public static let clientIdDefaultsKey = "Organum_gaClientId"
    public static let optOutDefaultsKey = "Organum_analyticsOptOut"

    private static let forbiddenParameterKeys: Set<String> = [
        "title", "track_title", "song", "song_title",
        "artist", "track_artist", "album",
        "url", "page_url", "artwork_url", "stream_url",
        "video_id", "videoid", "track_id",
        "email", "username", "user", "account", "name",
        "path", "file_path", "ip", "ip_address"
    ]

    public var measurementId: String
    public var apiSecret: String

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "pro.33rd.organum.analytics", qos: .utility)
    private let session: URLSession
    private let transport: ((URLRequest) -> Void)?
    private let isRunningTests: Bool

    private var currentSessionId: Int64 = Int64(Date().timeIntervalSince1970)
    private var lastEventTimestamp: TimeInterval = Date().timeIntervalSince1970
    private var playbackObserver: NSObjectProtocol?
    private var lastTrackedPlayKey: String = ""

    public init(
        defaults: UserDefaults = .standard,
        measurementId: String? = nil,
        apiSecret: String? = nil,
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        transport: ((URLRequest) -> Void)? = nil
    ) {
        self.defaults = defaults
        let plistMeasurementID = (bundle.infoDictionary?["OrganumGA4MeasurementID"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let envMeasurementID = environment["ORGANUM_GA4_MEASUREMENT_ID"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let explicitID = measurementId?.trimmingCharacters(in: .whitespacesAndNewlines), !explicitID.isEmpty {
            self.measurementId = explicitID
        } else if let plistID = plistMeasurementID, !plistID.isEmpty {
            self.measurementId = plistID
        } else if let envID = envMeasurementID, !envID.isEmpty {
            self.measurementId = envID
        } else {
            self.measurementId = Self.defaultMeasurementID
        }

        let plistSecret = (bundle.infoDictionary?["OrganumGA4Secret"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let envSecret = environment["ORGANUM_GA4_SECRET"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let explicitSecret = apiSecret?.trimmingCharacters(in: .whitespacesAndNewlines) {
            self.apiSecret = explicitSecret
        } else if let plistSecret = plistSecret, !plistSecret.isEmpty {
            self.apiSecret = plistSecret
        } else if let envSecret = envSecret, !envSecret.isEmpty {
            self.apiSecret = envSecret
        } else {
            self.apiSecret = ""
        }

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 8.0
        config.timeoutIntervalForResource = 12.0
        self.session = URLSession(configuration: config)
        self.transport = transport
        self.isRunningTests = (environment["XCTestConfigurationFilePath"] != nil) || (NSClassFromString("XCTestCase") != nil)
    }

    deinit {
        stopPlaybackObserving()
    }

    // MARK: - Opt-Out & Anonymous Client ID

    /// Users may opt out via `UserDefaults` (`Organum_analyticsOptOut = true`).
    public var isOptedOut: Bool {
        get { defaults.bool(forKey: Self.optOutDefaultsKey) }
        set { defaults.set(newValue, forKey: Self.optOutDefaultsKey) }
    }

    public var isEnabled: Bool {
        get { !isOptedOut }
        set { isOptedOut = !newValue }
    }

    /// Persistent anonymous UUID stored in `Organum_gaClientId`.
    public var clientId: String {
        if let existing = defaults.string(forKey: Self.clientIdDefaultsKey), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString.lowercased()
        defaults.set(generated, forKey: Self.clientIdDefaultsKey)
        return generated
    }

    public var isConfigured: Bool {
        return !measurementId.isEmpty && !apiSecret.isEmpty
    }

    // MARK: - System Metadata (Anonymous)

    public var chipModel: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        if size > 0 {
            var machine = [CChar](repeating: 0, count: size)
            sysctlbyname("machdep.cpu.brand_string", &machine, &size, nil, 0)
            let brand = String(cString: machine).trimmingCharacters(in: .whitespacesAndNewlines)
            if !brand.isEmpty {
                return String(brand.prefix(100))
            }
        }
        #if arch(arm64)
        return "Apple Silicon"
        #elseif arch(x86_64)
        return "Intel x86_64"
        #else
        return "macOS"
        #endif
    }

    public var architectureName: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    public var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    // MARK: - Playback State Observer

    public func startPlaybackObserving() {
        stopPlaybackObserving()
        playbackObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("Mooziac_PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            let state = NowPlayingManager.shared.currentState
            let mode = NowPlayingManager.shared.engineMode
            guard state.isPlaying,
                  !state.isAd,
                  !state.title.isEmpty,
                  state.title != "Not Playing" else {
                if state.title.isEmpty || state.title == "Not Playing" {
                    self.lastTrackedPlayKey = ""
                }
                return
            }

            let ephemeralTrackKey = "\(mode.rawValue)|\(state.trackID)|\(state.title)"
            guard ephemeralTrackKey != self.lastTrackedPlayKey else { return }
            self.lastTrackedPlayKey = ephemeralTrackKey
            self.trackPlay(mode: mode, hasVideo: state.hasVideo)
        }
    }

    public func stopPlaybackObserving() {
        if let token = playbackObserver {
            NotificationCenter.default.removeObserver(token)
            playbackObserver = nil
        }
    }

    // MARK: - GA4 Measurement Protocol Payload & Endpoint

    public func currentSessionId(now: Date = Date()) -> Int64 {
        let ts = now.timeIntervalSince1970
        if ts - lastEventTimestamp > 1800 {
            currentSessionId = Int64(ts)
        }
        lastEventTimestamp = ts
        return currentSessionId
    }

    public func buildEndpointURL() -> URL? {
        guard isConfigured else { return nil }
        var components = URLComponents(string: "https://www.google-analytics.com/mp/collect")
        components?.queryItems = [
            URLQueryItem(name: "measurement_id", value: measurementId),
            URLQueryItem(name: "api_secret", value: apiSecret)
        ]
        return components?.url
    }

    public func buildPayload(
        eventName: String,
        parameters: [String: Any] = [:],
        now: Date = Date(),
        localeCode: String? = nil,
        appVersion: String? = nil
    ) -> [String: Any] {
        let sanitizedEventName = sanitizeEventName(eventName)
        var params = sanitizeParameters(parameters)

        params["session_id"] = currentSessionId(now: now)
        params["app_name"] = "Organum"
        params["app_version"] = String((appVersion ?? UpdateManager.shared.currentVersion).prefix(100))
        params["app_build"] = String("\(UpdateManager.shared.currentBuild)".prefix(100))
        params["os_version"] = osVersion
        params["chip"] = chipModel
        params["arch"] = architectureName
        params["locale"] = String((localeCode ?? LocalizationManager.shared.currentLanguage.rawValue).prefix(100))
        if params["engagement_time_msec"] == nil {
            params["engagement_time_msec"] = 100
        }

        return [
            "client_id": clientId,
            "non_personalized_ads": true,
            "events": [
                [
                    "name": sanitizedEventName,
                    "params": params
                ]
            ]
        ]
    }

    public func buildPayloadData(
        eventName: String,
        parameters: [String: Any] = [:],
        now: Date = Date(),
        localeCode: String? = nil,
        appVersion: String? = nil
    ) -> Data? {
        let payload = buildPayload(
            eventName: eventName,
            parameters: parameters,
            now: now,
            localeCode: localeCode,
            appVersion: appVersion
        )
        return try? JSONSerialization.data(withJSONObject: payload, options: [])
    }

    // MARK: - Public Event Tracking API

    public func trackEvent(name: String, parameters: [String: Any] = [:]) {
        guard !isOptedOut else { return }

        // Capture MainActor / UI-bound defaults cleanly on caller thread before async dispatch
        let capturedLocale = LocalizationManager.shared.currentLanguage.rawValue
        let capturedVersion = UpdateManager.shared.currentVersion
        let capturedParams = sanitizeParameters(parameters)
        let capturedName = sanitizeEventName(name)

        queue.async { [weak self] in
            self?.dispatchEventSync(
                name: capturedName,
                parameters: capturedParams,
                localeCode: capturedLocale,
                appVersion: capturedVersion
            )
        }
    }

    public func trackAppLaunch(
        theme: PlayerDesign = PlayerDesign.current,
        audioQuality: MusicAudioQuality = MusicAudioQuality.current,
        language: AppLanguage = LocalizationManager.shared.currentLanguage
    ) {
        trackEvent(name: "app_launch", parameters: [
            "theme": Self.themeAnalyticsKey(theme),
            "audio_quality": audioQuality.rawValue,
            "language": language.rawValue
        ])
    }

    public func trackPlay(mode: PlaybackEngineMode, hasVideo: Bool = false) {
        trackPlay(mode: mode.rawValue, hasVideo: hasVideo)
    }

    public func trackPlay(mode: String, hasVideo: Bool = false) {
        let normalizedMode = (mode == PlaybackEngineMode.offline.rawValue) ? "offline" : "online"
        let quality = (normalizedMode == "online") ? MusicAudioQuality.current.rawValue : "local"
        trackEvent(name: "track_play", parameters: [
            "mode": normalizedMode,
            "has_video": hasVideo ? "true" : "false",
            "audio_quality": quality
        ])
    }

    public func trackAudioQualityChange(_ quality: MusicAudioQuality) {
        trackAudioQualityChange(quality.rawValue)
    }

    public func trackAudioQualityChange(_ qualityRaw: String) {
        trackEvent(name: "audio_quality_change", parameters: [
            "quality": qualityRaw
        ])
    }

    public func trackThemeChange(_ design: PlayerDesign) {
        trackThemeChange(Self.themeAnalyticsKey(design))
    }

    public func trackThemeChange(_ themeKey: String) {
        trackEvent(name: "theme_change", parameters: [
            "theme": themeKey
        ])
    }

    public func trackProgressStyleChange(_ style: ProgressStyle) {
        trackProgressStyleChange(style.rawValue)
    }

    public func trackProgressStyleChange(_ styleRaw: String) {
        trackEvent(name: "progress_style_change", parameters: [
            "style": styleRaw
        ])
    }

    public func trackLanguageChange(_ language: AppLanguage, source: String = "app") {
        trackLanguageChange(language.rawValue, source: source)
    }

    public func trackLanguageChange(_ languageCode: String, source: String = "app") {
        trackEvent(name: "language_change", parameters: [
            "language": languageCode,
            "source": source
        ])
    }

    public func trackUpdateCheck(userInitiated: Bool, result: String, targetVersion: String? = nil) {
        var params: [String: Any] = [
            "user_initiated": userInitiated ? "true" : "false",
            "result": result
        ]
        if let targetVersion = targetVersion, !targetVersion.isEmpty {
            params["target_version"] = targetVersion
        }
        trackEvent(name: "update_check", parameters: params)
    }

    public func flushPendingEventsForTesting(timeout: TimeInterval = 2.0) {
        let sem = DispatchSemaphore(value: 0)
        queue.async {
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + timeout)
    }

    // MARK: - Internal Helpers

    private func dispatchEventSync(
        name: String,
        parameters: [String: Any],
        localeCode: String,
        appVersion: String
    ) {
        guard !isOptedOut else { return }
        guard let url = buildEndpointURL() else { return }
        guard let body = buildPayloadData(
            eventName: name,
            parameters: parameters,
            localeCode: localeCode,
            appVersion: appVersion
        ) else { return }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8.0)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Organum/\(appVersion)", forHTTPHeaderField: "User-Agent")
        request.httpBody = body

        if let transport = transport {
            transport(request)
            return
        }

        // Do not emit live GA4 network traffic during XCTest execution unless a mock transport is provided.
        guard !isRunningTests else { return }

        let task = session.dataTask(with: request) { _, response, error in
            if let error = error {
                Log.general.debug("Analytics dispatch skipped: \(error.localizedDescription)")
            } else if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                Log.general.debug("Analytics endpoint returned HTTP \(http.statusCode)")
            }
        }
        task.resume()
    }

    private func sanitizeEventName(_ raw: String) -> String {
        let cleaned = raw
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9_]", with: "_", options: .regularExpression)
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let base = trimmed.isEmpty ? "custom_event" : trimmed
        return String(base.prefix(40))
    }

    private func sanitizeParameters(_ raw: [String: Any]) -> [String: Any] {
        var clean: [String: Any] = [:]
        for (rawKey, rawValue) in raw {
            let key = rawKey
                .lowercased()
                .replacingOccurrences(of: "[^a-z0-9_]", with: "_", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
            guard !key.isEmpty, key.count <= 40 else { continue }
            guard !Self.forbiddenParameterKeys.contains(key) else { continue }

            switch rawValue {
            case let s as String:
                clean[key] = String(s.prefix(100))
            case let i as Int:
                clean[key] = i
            case let i64 as Int64:
                clean[key] = i64
            case let d as Double where d.isFinite:
                clean[key] = d
            case let b as Bool:
                clean[key] = b ? "true" : "false"
            default:
                clean[key] = String(describing: rawValue).prefix(100).description
            }
        }
        return clean
    }

    public static func themeAnalyticsKey(_ design: PlayerDesign) -> String {
        switch design {
        case .adaptive: return "adaptive"
        case .darkMode: return "oled_dark"
        case .glassMode: return "crystal_glass"
        case .liquidFluid: return "liquid_fluid"
        }
    }
}
