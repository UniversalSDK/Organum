import AppKit
import CryptoKit
import Foundation

public final class UpdateManager: NSObject, URLSessionDownloadDelegate {
    public static let shared = UpdateManager()

    public static let defaultPrimaryManifestURL = "https://organum.33rd.pro/api/latest.json"
    public static let defaultFallbackManifestURL = "https://github.com/UniversalSDK/Organum/releases/latest/download/latest.json"
    public static let defaultHomepageURL = "https://organum.33rd.pro"

    public static let lastCheckDefaultsKey = "Organum_lastUpdateCheckTimestamp"
    public static let autoCheckDefaultsKey = "Organum_autoCheckUpdates"
    public static let skippedVersionDefaultsKey = "Organum_skippedUpdateVersion"

    public struct ReleaseInfo: Codable, Equatable {
        public let version: String
        public let build: Int?
        public let releaseDate: String?
        public let downloadUrl: String?
        public let zipUrl: String?
        public let githubDownloadUrl: String?
        public let githubZipUrl: String?
        public let sha256: String?
        public let zipSha256: String?
        public let releaseNotes: String
        public let minOS: String?
        public let htmlUrl: String?

        public init(
            version: String,
            build: Int? = nil,
            releaseDate: String? = nil,
            downloadUrl: String? = nil,
            zipUrl: String? = nil,
            githubDownloadUrl: String? = nil,
            githubZipUrl: String? = nil,
            sha256: String? = nil,
            zipSha256: String? = nil,
            releaseNotes: String = "",
            minOS: String? = nil,
            htmlUrl: String? = nil
        ) {
            self.version = version
            self.build = build
            self.releaseDate = releaseDate
            self.downloadUrl = downloadUrl
            self.zipUrl = zipUrl
            self.githubDownloadUrl = githubDownloadUrl
            self.githubZipUrl = githubZipUrl
            self.sha256 = sha256
            self.zipSha256 = zipSha256
            self.releaseNotes = releaseNotes
            self.minOS = minOS
            self.htmlUrl = htmlUrl
        }

        public var preferredZipURL: URL? {
            if let s = zipUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, let u = URL(string: s) {
                return u
            }
            if let s = githubZipUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, let u = URL(string: s) {
                return u
            }
            return nil
        }

        public var preferredDmgURL: URL? {
            if let s = downloadUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, let u = URL(string: s) {
                return u
            }
            if let s = githubDownloadUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, let u = URL(string: s) {
                return u
            }
            return nil
        }

        public var preferredWebURL: URL? {
            if let s = htmlUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, let u = URL(string: s) {
                return u
            }
            return URL(string: UpdateManager.defaultHomepageURL)
        }
    }

    public var repositoryOwner: String = "UniversalSDK"
    public var repositoryName: String = "Organum"
    public var primaryManifestURL: String = UpdateManager.defaultPrimaryManifestURL
    public var fallbackManifestURL: String = UpdateManager.defaultFallbackManifestURL
    public var checkIntervalSeconds: TimeInterval = 12 * 3600

    private let defaults: UserDefaults
    private let bundle: Bundle
    private let session: URLSession
    private var isChecking = false
    private var backgroundTimer: Timer?

    private var activeDownloadTask: URLSessionDownloadTask?
    private var activeDownloadSession: URLSession?
    private var progressWindow: NSWindow?
    private var progressIndicator: NSProgressIndicator?
    private var statusLabel: NSTextField?
    private var percentLabel: NSTextField?
    private var pendingRelease: ReleaseInfo?
    private var pendingDownloadIsZip: Bool = true
    private var pendingExpectedSha256: String?
    private var pendingFallbackURL: URL?
    private var pendingWebURL: URL?

    public init(
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main,
        session: URLSession? = nil
    ) {
        self.defaults = defaults
        self.bundle = bundle
        if let session = session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.timeoutIntervalForRequest = 10.0
            cfg.timeoutIntervalForResource = 20.0
            self.session = URLSession(configuration: cfg)
        }
        super.init()
    }

    deinit {
        backgroundTimer?.invalidate()
        backgroundTimer = nil
    }

    public var currentVersion: String {
        return bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.0"
    }

    public var currentBuild: Int {
        if let raw = bundle.infoDictionary?["CFBundleVersion"] as? String,
           let parsed = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return 40
    }

    public var isAutoCheckEnabled: Bool {
        get {
            if defaults.object(forKey: Self.autoCheckDefaultsKey) == nil {
                return true
            }
            return defaults.bool(forKey: Self.autoCheckDefaultsKey)
        }
        set {
            defaults.set(newValue, forKey: Self.autoCheckDefaultsKey)
        }
    }

    // MARK: - Scheduling & Throttling

    public func shouldRunBackgroundCheck(now: Date = Date()) -> Bool {
        guard isAutoCheckEnabled else { return false }
        let lastCheck = defaults.double(forKey: Self.lastCheckDefaultsKey)
        guard lastCheck > 0 else { return true }
        return now.timeIntervalSince1970 - lastCheck >= checkIntervalSeconds
    }

    /// Schedules automatic background update checks throttled to once every 12 hours.
    public func scheduleBackgroundUpdateCheck(initialDelay: TimeInterval = 8.0) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.backgroundTimer?.invalidate()
            guard self.isAutoCheckEnabled else { return }

            let timer = Timer(timeInterval: self.checkIntervalSeconds, repeats: true) { [weak self] _ in
                self?.checkForUpdates(userInitiated: false)
            }
            self.backgroundTimer = timer
            RunLoop.main.add(timer, forMode: .common)

            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, initialDelay)) { [weak self] in
                self?.checkForUpdates(userInitiated: false)
            }
        }
    }

    // MARK: - Update Check Flow

    public func checkForUpdates(userInitiated: Bool = false) {
        guard !isChecking else { return }
        if !userInitiated && !shouldRunBackgroundCheck() {
            return
        }

        isChecking = true
        defaults.set(Date().timeIntervalSince1970, forKey: Self.lastCheckDefaultsKey)

        fetchManifest(from: primaryManifestURL) { [weak self] primaryRelease, primaryError in
            guard let self = self else { return }
            if let release = primaryRelease {
                self.isChecking = false
                self.handleFetchedRelease(release, userInitiated: userInitiated)
                return
            }

            Log.general.debug("Primary manifest fetch failed (\(primaryError?.localizedDescription ?? "invalid")); trying fallback.")
            self.fetchManifest(from: self.fallbackManifestURL) { [weak self] fallbackRelease, fallbackError in
                guard let self = self else { return }
                self.isChecking = false

                if let release = fallbackRelease {
                    self.handleFetchedRelease(release, userInitiated: userInitiated)
                    return
                }

                AnalyticsManager.shared.trackUpdateCheck(userInitiated: userInitiated, result: "failed")
                let detail = fallbackError?.localizedDescription ?? primaryError?.localizedDescription ?? "Unknown error"
                Log.general.error("Update check failed across primary and fallback feeds: \(detail)")

                if userInitiated {
                    DispatchQueue.main.async {
                        self.showAlert(
                            title: L("Update Check Failed", "Ошибка проверки обновлений"),
                            message: L(
                                "Unable to check for updates. Please check your internet connection.",
                                "Не удалось проверить обновления. Проверьте подключение к интернету."
                            ),
                            style: .warning
                        )
                    }
                }
            }
        }
    }

    private func fetchManifest(from urlString: String, completion: @escaping (ReleaseInfo?, Error?) -> Void) {
        guard let url = URL(string: urlString) else {
            completion(nil, NSError(domain: "UpdateError", code: -10, userInfo: [NSLocalizedDescriptionKey: "Invalid manifest URL"]))
            return
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10.0)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Organum/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let task = session.dataTask(with: request) { [weak self] data, response, error in
            if let error = error {
                completion(nil, error)
                return
            }
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                completion(nil, NSError(domain: "UpdateError", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"]))
                return
            }
            guard let data = data, let self = self else {
                completion(nil, NSError(domain: "UpdateError", code: -11, userInfo: [NSLocalizedDescriptionKey: "Empty manifest response"]))
                return
            }
            guard let release = self.parseManifest(data: data) else {
                completion(nil, NSError(domain: "UpdateError", code: -12, userInfo: [NSLocalizedDescriptionKey: "Invalid update manifest format"]))
                return
            }
            completion(release, nil)
        }
        task.resume()
    }

    /// Parses Organum/Dopamine `latest.json` (and defensively supports GitHub Releases API JSON).
    public func parseManifest(data: Data) -> ReleaseInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let message = obj["message"] as? String, message.lowercased().contains("not found") {
            return nil
        }

        // Standard camelCase Codable path when "version" exists cleanly
        if let rawVersion = obj["version"] as? String, !rawVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let buildInt: Int? = {
                if let b = obj["build"] as? Int { return b }
                if let s = obj["build"] as? String { return Int(s) }
                return nil
            }()
            let notes = (obj["releaseNotes"] as? String)
                ?? (obj["release_notes"] as? String)
                ?? (obj["body"] as? String)
                ?? ""
            return ReleaseInfo(
                version: rawVersion.trimmingCharacters(in: .whitespacesAndNewlines),
                build: buildInt,
                releaseDate: obj["releaseDate"] as? String ?? obj["published_at"] as? String,
                downloadUrl: obj["downloadUrl"] as? String ?? obj["dmg_url"] as? String,
                zipUrl: obj["zipUrl"] as? String ?? obj["zip_url"] as? String,
                githubDownloadUrl: obj["githubDownloadUrl"] as? String,
                githubZipUrl: obj["githubZipUrl"] as? String,
                sha256: obj["sha256"] as? String ?? obj["dmg_sha256"] as? String,
                zipSha256: obj["zipSha256"] as? String ?? obj["zip_sha256"] as? String,
                releaseNotes: notes,
                minOS: obj["minOS"] as? String ?? obj["min_os"] as? String,
                htmlUrl: obj["htmlUrl"] as? String ?? obj["html_url"] as? String
            )
        }

        // Fallback for GitHub Releases API payload (`tag_name` + `assets`)
        guard let tagName = (obj["tag_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tagName.isEmpty else {
            return nil
        }

        var zipDownload: String? = obj["zip_url"] as? String
        var dmgDownload: String? = obj["dmg_url"] as? String ?? obj["downloadUrl"] as? String
        if let assets = obj["assets"] as? [[String: Any]] {
            for asset in assets {
                guard let name = asset["name"] as? String,
                      let dl = asset["browser_download_url"] as? String else { continue }
                let lower = name.lowercased()
                if lower.hasSuffix(".zip") {
                    zipDownload = dl
                } else if lower.hasSuffix(".dmg") {
                    dmgDownload = dl
                }
            }
        }

        return ReleaseInfo(
            version: tagName,
            build: nil,
            releaseDate: obj["published_at"] as? String,
            downloadUrl: dmgDownload,
            zipUrl: zipDownload,
            githubDownloadUrl: dmgDownload,
            githubZipUrl: zipDownload,
            sha256: nil,
            zipSha256: nil,
            releaseNotes: (obj["body"] as? String) ?? "",
            minOS: nil,
            htmlUrl: obj["html_url"] as? String
        )
    }

    private func handleFetchedRelease(_ release: ReleaseInfo, userInitiated: Bool) {
        let newer = isReleaseNewer(release, currentVersion: currentVersion, currentBuild: currentBuild)
        let compatible = isOSCompatible(minOS: release.minOS)

        if newer && compatible {
            AnalyticsManager.shared.trackUpdateCheck(
                userInitiated: userInitiated,
                result: "update_available",
                targetVersion: release.version
            )

            if !userInitiated && defaults.string(forKey: Self.skippedVersionDefaultsKey) == release.version {
                return
            }

            DispatchQueue.main.async {
                self.showUpdateAvailableAlert(release: release)
            }
        } else {
            AnalyticsManager.shared.trackUpdateCheck(userInitiated: userInitiated, result: "up_to_date")
            if userInitiated {
                DispatchQueue.main.async {
                    let msgTemplate = L(
                        "Organum %@ is currently the newest version available.",
                        "Organum %@ — самая новая доступная версия."
                    )
                    self.showAlert(
                        title: L("You're up to date!", "У вас актуальная версия!"),
                        message: String(format: msgTemplate, self.currentVersion),
                        style: .informational
                    )
                }
            }
        }
    }

    // MARK: - Version & OS Comparison

    private func normalizedNumericParts(_ raw: String) -> [Int] {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let base = trimmed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? trimmed
        return base.split(separator: ".").compactMap { Int($0) }
    }

    /// Compare semantic versions (e.g. "v1.4.0" vs "1.3.5-organum").
    public func isVersion(_ remote: String, newerThan local: String) -> Bool {
        let remoteParts = normalizedNumericParts(remote)
        let localParts = normalizedNumericParts(local)
        let maxCount = max(remoteParts.count, localParts.count)
        guard maxCount > 0 else { return false }

        for i in 0..<maxCount {
            let r = i < remoteParts.count ? remoteParts[i] : 0
            let l = i < localParts.count ? localParts[i] : 0
            if r > l { return true }
            if r < l { return false }
        }
        return false
    }

    public func isReleaseNewer(_ release: ReleaseInfo, currentVersion: String, currentBuild: Int) -> Bool {
        if isVersion(release.version, newerThan: currentVersion) {
            return true
        }
        let remoteParts = normalizedNumericParts(release.version)
        let localParts = normalizedNumericParts(currentVersion)
        let maxCount = max(remoteParts.count, localParts.count)
        let equalNumeric = (0..<maxCount).allSatisfy { idx in
            let r = idx < remoteParts.count ? remoteParts[idx] : 0
            let l = idx < localParts.count ? localParts[idx] : 0
            return r == l
        }
        if equalNumeric {
            if let remoteBuild = release.build, remoteBuild > currentBuild {
                return true
            }
        }
        return false
    }

    public func isOSCompatible(
        minOS: String?,
        currentOS: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> Bool {
        guard let minOS = minOS?.trimmingCharacters(in: .whitespacesAndNewlines), !minOS.isEmpty else {
            return true
        }
        let req = normalizedNumericParts(minOS)
        guard !req.isEmpty else { return true }
        let cur = [currentOS.majorVersion, currentOS.minorVersion, currentOS.patchVersion]
        for i in 0..<max(req.count, cur.count) {
            let r = i < req.count ? req[i] : 0
            let c = i < cur.count ? cur[i] : 0
            if c > r { return true }
            if c < r { return false }
        }
        return true
    }

    private func formatCompactReleaseNotes(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty &&
                !line.starts(with: "##") &&
                !line.starts(with: "###") &&
                !line.starts(with: "---") &&
                !line.starts(with: "|")
            }
        let bulletLines = lines.map { line -> String in
            if line.starts(with: "- ") {
                return "• " + line.dropFirst(2)
            } else if line.starts(with: "* ") {
                return "• " + line.dropFirst(2)
            } else if line.starts(with: "•") {
                return line
            }
            return "• " + line
        }
        if bulletLines.isEmpty {
            return "• " + L("Performance improvements and bug fixes.", "Повышение производительности и исправление ошибок.")
        }
        return bulletLines.joined(separator: "\n")
    }

    // MARK: - Localized Update Dialogs

    private func showUpdateAvailableAlert(release: ReleaseInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        let titleBase = L("New Update Available!", "Доступно новое обновление!")
        alert.messageText = "\(titleBase) (v\(release.version))"

        let currentTemplate = L(
            "You are currently running Organum %@.",
            "Сейчас у вас установлена версия Organum %@."
        )
        let whatsNewHeader = L("What's New:", "Что нового:")
        let formattedNotes = formatCompactReleaseNotes(release.releaseNotes)
        alert.informativeText = "\(String(format: currentTemplate, currentVersion))\n\n\(whatsNewHeader)\n\(formattedNotes)"
        alert.alertStyle = .informational
        if let appIcon = NSApp.applicationIconImage {
            alert.icon = appIcon
        }

        alert.addButton(withTitle: L("Update & Relaunch", "Обновить и перезапустить"))
        alert.addButton(withTitle: L("Later", "Позже"))
        alert.addButton(withTitle: L("Open Website", "Открыть сайт"))

        self.pendingWebURL = release.preferredWebURL

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            defaults.removeObject(forKey: Self.skippedVersionDefaultsKey)
            startInAppDownloadAndInstall(release: release)
        case .alertSecondButtonReturn:
            defaults.set(release.version, forKey: Self.skippedVersionDefaultsKey)
        case .alertThirdButtonReturn:
            if let web = pendingWebURL {
                NSWorkspace.shared.open(web)
            }
        default:
            break
        }
    }

    // MARK: - In-App Download, Verification & Safe Installation

    public func startInAppDownloadAndInstall(release: ReleaseInfo) {
        let zipURL = release.preferredZipURL
        let dmgURL = release.preferredDmgURL
        let downloadURL: URL?
        let isZip: Bool
        let expectedSha: String?

        if let z = zipURL {
            downloadURL = z
            isZip = true
            expectedSha = release.zipSha256
        } else if let d = dmgURL {
            downloadURL = d
            isZip = false
            expectedSha = release.sha256
        } else {
            if let web = release.preferredWebURL {
                NSWorkspace.shared.open(web)
            }
            return
        }

        guard let targetURL = downloadURL else { return }

        self.pendingRelease = release
        self.pendingDownloadIsZip = isZip
        self.pendingExpectedSha256 = expectedSha
        self.pendingFallbackURL = dmgURL ?? release.preferredWebURL
        self.pendingWebURL = release.preferredWebURL

        showProgressUI(version: release.version)

        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        let dlSession = URLSession(configuration: config, delegate: self, delegateQueue: OperationQueue.main)
        self.activeDownloadSession = dlSession
        let task = dlSession.downloadTask(with: targetURL)
        self.activeDownloadTask = task
        task.resume()
    }

    private func showProgressUI(version: String) {
        progressWindow?.close()

        let width: CGFloat = 380
        let height: CGFloat = 134
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L("Updating Organum", "Обновление Organum")
        window.center()
        window.isReleasedWhenClosed = false
        window.level = .floating

        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        contentView.wantsLayer = true

        let iconView = NSImageView(frame: NSRect(x: 18, y: height - 58, width: 44, height: 44))
        if let appIcon = NSApp.applicationIconImage {
            iconView.image = appIcon
        } else {
            let config = NSImage.SymbolConfiguration(pointSize: 30, weight: .regular)
            iconView.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: "Updating")?.withSymbolConfiguration(config)
        }
        contentView.addSubview(iconView)

        let dlTemplate = L("Downloading Organum %@…", "Загрузка Organum %@…")
        let titleLabel = NSTextField(labelWithString: String(format: dlTemplate, version))
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.frame = NSRect(x: 72, y: height - 36, width: width - 88, height: 18)
        contentView.addSubview(titleLabel)
        self.statusLabel = titleLabel

        let pIndicator = NSProgressIndicator(frame: NSRect(x: 72, y: height - 62, width: width - 148, height: 14))
        pIndicator.isIndeterminate = false
        pIndicator.minValue = 0.0
        pIndicator.maxValue = 100.0
        pIndicator.doubleValue = 0.0
        contentView.addSubview(pIndicator)
        self.progressIndicator = pIndicator

        let pctLabel = NSTextField(labelWithString: "0%")
        pctLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pctLabel.alignment = .right
        pctLabel.textColor = NSColor.secondaryLabelColor
        pctLabel.frame = NSRect(x: width - 70, y: height - 64, width: 52, height: 16)
        contentView.addSubview(pctLabel)
        self.percentLabel = pctLabel

        let cancelButton = NSButton(title: L("Cancel", "Отмена"), target: self, action: #selector(cancelDownload))
        cancelButton.bezelStyle = .rounded
        cancelButton.sizeToFit()
        let btnW = max(78, cancelButton.frame.width + 16)
        cancelButton.frame = NSRect(x: width - btnW - 16, y: 12, width: btnW, height: 26)
        contentView.addSubview(cancelButton)

        window.contentView = contentView
        self.progressWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func cancelDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadSession = nil
        progressWindow?.close()
        progressWindow = nil
    }

    // MARK: - URLSessionDownloadDelegate

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        let percent = Int(progress * 100)

        DispatchQueue.main.async { [weak self] in
            self?.progressIndicator?.doubleValue = progress * 100.0
            self?.percentLabel?.stringValue = "\(percent)%"
        }
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let isZip = pendingDownloadIsZip
        let expectedSha = pendingExpectedSha256

        DispatchQueue.main.async { [weak self] in
            self?.statusLabel?.stringValue = L("Verifying checksum…", "Проверка контрольной суммы…")
            self?.progressIndicator?.isIndeterminate = true
            self?.progressIndicator?.startAnimation(nil)
            self?.percentLabel?.stringValue = ""
        }

        let workID = UUID().uuidString
        let ext = isZip ? "zip" : "dmg"
        let tempArchiveURL = FileManager.default.temporaryDirectory.appendingPathComponent("organum_update_\(workID).\(ext)")
        let extractDir = FileManager.default.temporaryDirectory.appendingPathComponent("organum_extract_\(workID)", isDirectory: true)

        do {
            try? FileManager.default.removeItem(at: tempArchiveURL)
            try? FileManager.default.removeItem(at: extractDir)
            try FileManager.default.copyItem(at: location, to: tempArchiveURL)

            if let expected = expectedSha?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty {
                let actual = Self.computeSHA256(url: tempArchiveURL)
                guard actual.lowercased() == expected.lowercased() else {
                    try? FileManager.default.removeItem(at: tempArchiveURL)
                    throw NSError(
                        domain: "UpdateError",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Downloaded package SHA-256 verification failed."]
                    )
                }
            }

            DispatchQueue.main.async { [weak self] in
                self?.statusLabel?.stringValue = L("Installing update & restarting…", "Установка обновления и перезапуск…")
            }

            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

            if isZip {
                try extractZipArchive(archiveURL: tempArchiveURL, to: extractDir)
            } else {
                try extractDMGImage(dmgURL: tempArchiveURL, to: extractDir)
            }

            let extractedAppURL = try locateOrganumBundle(in: extractDir)
            let targetAppPath = resolveInstallTargetPath()

            let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("organum_relaunch_\(workID).sh")
            let backupAppPath = "\(targetAppPath).backup.\(workID)"
            let currentPID = ProcessInfo.processInfo.processIdentifier

            let scriptContent = """
            #!/bin/bash
            set -e
            TARGET='\(Self.shellSingleQuoted(targetAppPath))'
            STAGED='\(Self.shellSingleQuoted(extractedAppURL.path))'
            BACKUP='\(Self.shellSingleQuoted(backupAppPath))'
            EXTRACT_DIR='\(Self.shellSingleQuoted(extractDir.path))'
            ARCHIVE='\(Self.shellSingleQuoted(tempArchiveURL.path))'
            SELF_SCRIPT='\(Self.shellSingleQuoted(scriptURL.path))'
            PID=\(currentPID)

            for _ in $(seq 1 150); do
                if ! kill -0 "$PID" 2>/dev/null; then
                    break
                fi
                sleep 0.1
            done

            mkdir -p "$(dirname "$TARGET")"
            if [ -d "$TARGET" ]; then
                rm -rf "$BACKUP"
                mv "$TARGET" "$BACKUP"
            fi

            if /usr/bin/ditto "$STAGED" "$TARGET"; then
                /usr/bin/xattr -d -r com.apple.quarantine "$TARGET" 2>/dev/null || true
                rm -rf "$BACKUP"
            else
                if [ -d "$BACKUP" ]; then
                    rm -rf "$TARGET"
                    mv "$BACKUP" "$TARGET"
                fi
                exit 1
            fi

            /usr/bin/open "$TARGET"
            rm -rf "$EXTRACT_DIR" "$ARCHIVE" "$SELF_SCRIPT"
            """

            try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            DispatchQueue.main.async { [weak self] in
                self?.activeDownloadSession?.finishTasksAndInvalidate()
                self?.activeDownloadSession = nil
                self?.progressWindow?.close()
                self?.progressWindow = nil

                let relaunchProcess = Process()
                relaunchProcess.executableURL = URL(fileURLWithPath: "/bin/bash")
                relaunchProcess.arguments = [scriptURL.path]

                do {
                    try relaunchProcess.run()
                    NSApp.terminate(nil)
                } catch {
                    Log.general.error("Failed to launch Organum update relaunch script: \(error.localizedDescription)")
                    self?.handleUpdateFailure(error: error)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: tempArchiveURL)
            try? FileManager.default.removeItem(at: extractDir)
            DispatchQueue.main.async { [weak self] in
                self?.activeDownloadSession?.finishTasksAndInvalidate()
                self?.activeDownloadSession = nil
                self?.progressWindow?.close()
                self?.progressWindow = nil
                self?.handleUpdateFailure(error: error)
            }
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }

        DispatchQueue.main.async { [weak self] in
            self?.activeDownloadSession?.finishTasksAndInvalidate()
            self?.activeDownloadSession = nil
            self?.progressWindow?.close()
            self?.progressWindow = nil
            self?.handleUpdateFailure(error: error)
        }
    }

    // MARK: - Archive Extraction & Bundle Resolution

    private func extractZipArchive(archiveURL: URL, to extractDir: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-xk", archiveURL.path, extractDir.path]
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw NSError(domain: "UpdateError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to extract Organum ZIP archive."])
        }
    }

    private func extractDMGImage(dmgURL: URL, to extractDir: URL) throws {
        let mountDir = FileManager.default.temporaryDirectory.appendingPathComponent("organum_dmg_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)

        defer {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", mountDir.path, "-force", "-quiet"]
            try? detach.run()
            detach.waitUntilExit()
            try? FileManager.default.removeItem(at: mountDir)
        }

        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmgURL.path, "-nobrowse", "-readonly", "-noverify", "-mountpoint", mountDir.path, "-quiet"]
        try attach.run()
        attach.waitUntilExit()

        guard attach.terminationStatus == 0 else {
            throw NSError(domain: "UpdateError", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to mount Organum DMG image."])
        }

        let mountedApp = try locateOrganumBundle(in: mountDir)
        let stagedApp = extractDir.appendingPathComponent("Organum.app", isDirectory: true)

        let copyProc = Process()
        copyProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        copyProc.arguments = [mountedApp.path, stagedApp.path]
        try copyProc.run()
        copyProc.waitUntilExit()

        guard copyProc.terminationStatus == 0 else {
            throw NSError(domain: "UpdateError", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to copy Organum.app from disk image."])
        }
    }

    private func locateOrganumBundle(in directory: URL) throws -> URL {
        let direct = directory.appendingPathComponent("Organum.app", isDirectory: true)
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }

        if let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for item in contents where item.pathExtension.lowercased() == "app" {
                let infoPlist = item.appendingPathComponent("Contents/Info.plist")
                if let plistData = try? Data(contentsOf: infoPlist),
                   let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                   let bundleId = plist["CFBundleIdentifier"] as? String,
                   bundleId == "app.mooziac.mac" {
                    return item
                }
            }
        }

        throw NSError(
            domain: "UpdateError",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Update package does not contain Organum.app."]
        )
    }

    public func resolveInstallTargetPath() -> String {
        let currentBundlePath = bundle.bundleURL.path
        if currentBundlePath.hasSuffix("Organum.app"),
           !currentBundlePath.contains("/.build/"),
           !currentBundlePath.contains("/var/folders/"),
           !currentBundlePath.contains("/DerivedData/") {
            return currentBundlePath
        }

        let systemApp = "/Applications/Organum.app"
        if FileManager.default.isWritableFile(atPath: "/Applications") || FileManager.default.isWritableFile(atPath: systemApp) {
            return systemApp
        }

        return (NSHomeDirectory() as NSString).appendingPathComponent("Applications/Organum.app")
    }

    // MARK: - Helpers & Alerts

    public static func computeSHA256(url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { handle.closeFile() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 65_536)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func shellSingleQuoted(_ value: String) -> String {
        return value.replacingOccurrences(of: "'", with: "'\\''")
    }

    private func handleUpdateFailure(error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("In-App Update Failed", "Не удалось обновить автоматически")
        let msgTemplate = L(
            "Unable to install update automatically: %@\n\nWould you like to download it from the Organum website instead?",
            "Не удалось автоматически установить обновление: %@\n\nОткрыть страницу загрузки Organum?"
        )
        alert.informativeText = String(format: msgTemplate, error.localizedDescription)
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("Open Website", "Открыть сайт"))
        alert.addButton(withTitle: L("Cancel", "Отмена"))

        let resp = alert.runModal()
        if resp == .alertFirstButtonReturn, let fallback = pendingWebURL ?? pendingFallbackURL {
            NSWorkspace.shared.open(fallback)
        }
    }

    private func showAlert(title: String, message: String, style: NSAlert.Style) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.addButton(withTitle: L("OK", "ОК"))
        alert.runModal()
    }
}
