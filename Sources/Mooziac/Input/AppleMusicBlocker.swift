import AppKit
import Foundation

/// Built-in replacement for external `noTunes`: suppresses unintended launches of
/// Apple Music / iTunes (for example when `rcd` reacts to hardware media keys) while
/// Organum is running, without popping Organum's window open unexpectedly.
public final class AppleMusicBlocker {
    public static let shared = AppleMusicBlocker()

    public static let defaultsKey = "Organum_blockAppleMusicEnabled"
    public static let didChangeStateNotification = Notification.Name("Organum_AppleMusicBlockerDidChangeState")
    public static let blockedBundleIdentifiers: Set<String> = [
        "com.apple.Music",
        "com.apple.iTunes"
    ]

    private let defaults: UserDefaults
    private let workspaceNotificationCenter: NotificationCenter
    private var willLaunchObserver: NSObjectProtocol?
    private var didLaunchObserver: NSObjectProtocol?

    public init(
        defaults: UserDefaults = .standard,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.defaults = defaults
        self.workspaceNotificationCenter = workspaceNotificationCenter
    }

    deinit {
        stopMonitoring()
    }

    public var isEnabled: Bool {
        get { defaults.object(forKey: Self.defaultsKey) as? Bool ?? true }
        set {
            guard isEnabled != newValue else { return }
            defaults.set(newValue, forKey: Self.defaultsKey)
            if newValue {
                startMonitoring()
            } else {
                stopMonitoring()
            }
            NotificationCenter.default.post(name: Self.didChangeStateNotification, object: nil)
        }
    }

    public func shouldBlock(bundleIdentifier: String?) -> Bool {
        guard isEnabled, let bundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleID.isEmpty else {
            return false
        }
        return Self.blockedBundleIdentifiers.contains(bundleID)
    }

    public func startMonitoring() {
        guard isEnabled else { return }

        if willLaunchObserver == nil {
            willLaunchObserver = workspaceNotificationCenter.addObserver(
                forName: NSWorkspace.willLaunchApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                self?.handleWorkspaceLaunchNotification(notification)
            }
        }

        if didLaunchObserver == nil {
            didLaunchObserver = workspaceNotificationCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                self?.handleWorkspaceLaunchNotification(notification)
            }
        }
    }

    public func stopMonitoring() {
        if let observer = willLaunchObserver {
            workspaceNotificationCenter.removeObserver(observer)
            willLaunchObserver = nil
        }
        if let observer = didLaunchObserver {
            workspaceNotificationCenter.removeObserver(observer)
            didLaunchObserver = nil
        }
    }

    private func handleWorkspaceLaunchNotification(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        guard shouldBlock(bundleIdentifier: app.bundleIdentifier) else {
            return
        }

        Log.general.info("AppleMusicBlocker suppressed launch of \(app.bundleIdentifier ?? "unknown")")
        if !app.forceTerminate() {
            _ = app.terminate()
        }
    }
}
