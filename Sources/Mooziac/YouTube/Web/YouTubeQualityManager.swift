import Foundation
import WebKit

/// Preferred audio streaming quality for YouTube Music playback.
public enum MusicAudioQuality: String, CaseIterable, Codable {
    case high = "AUDIO_QUALITY_HIGH"
    case medium = "AUDIO_QUALITY_MEDIUM"
    case low = "AUDIO_QUALITY_LOW"

    public static let didChangeNotification = Notification.Name("Organum_MusicAudioQualityDidChange")
    private static let defaultsKey = "Organum_ytMusicAudioQuality"

    public static var current: MusicAudioQuality {
        get {
            if let raw = UserDefaults.standard.string(forKey: defaultsKey),
               let parsed = MusicAudioQuality(rawValue: raw) {
                return parsed
            }
            return .high
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
            NotificationCenter.default.post(name: didChangeNotification, object: newValue)
        }
    }

    public var shortName: String {
        switch self {
        case .high: return L("Maximum", "Максимальное")
        case .medium: return L("Balanced", "Среднее")
        case .low: return L("Data Saver", "Экономное")
        }
    }

    public var displayName: String {
        switch self {
        case .high: return L("Maximum (up to 256 kbps)", "Максимальное (до 256 кбит/с)")
        case .medium: return L("Balanced (128 kbps)", "Среднее (128 кбит/с)")
        case .low: return L("Data Saver (64 kbps)", "Экономное (64 кбит/с)")
        }
    }

    var legacyStorageValue: String {
        switch self {
        case .high: return "high"
        case .medium: return "normal"
        case .low: return "low"
        }
    }

    var videoRangePair: (min: String, max: String) {
        switch self {
        case .high: return ("large", "hd720")
        case .medium: return ("small", "medium")
        case .low: return ("tiny", "small")
        }
    }
}

public final class YouTubeQualityManager {
    public static let shared = YouTubeQualityManager()

    public private(set) var currentQuality: VideoQuality = .auto
    public private(set) var availableQualities: [VideoQuality] = []
    public private(set) var is4KAvailable: Bool = false
    public private(set) var is4KActive: Bool = false

    public var preferredQuality: VideoQuality {
        get {
            if let saved = UserDefaults.standard.string(forKey: "MooziacYouTube_preferredQuality"),
               let q = VideoQuality(rawValue: saved) {
                return q
            }
            return .fhd1080 // Default to 1080p Full HD for cool thermals and efficient battery life
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "MooziacYouTube_preferredQuality")
        }
    }

    private init() {}

    /// Script that monitors and controls YouTube playback quality
    public static let qualityControlScript = WKUserScript(
        source: """
        (function() {
            'use strict';
            if (window.__mooziacQualityInjected) return;
            window.__mooziacQualityInjected = true;

            function getPlayer() {
                return document.getElementById('movie_player') || document.querySelector('.html5-video-player');
            }

            window.__mooziacSetQuality = function(targetQuality) {
                var player = getPlayer();
                if (!player) return false;
                try {
                    if (typeof player.setPlaybackQualityRange === 'function') {
                        player.setPlaybackQualityRange(targetQuality, targetQuality);
                    }
                    if (typeof player.setPlaybackQuality === 'function') {
                        player.setPlaybackQuality(targetQuality);
                    }
                    return true;
                } catch(e) {
                    return false;
                }
            };

            window.__mooziacGetQualityInfo = function() {
                var player = getPlayer();
                if (!player) return null;
                try {
                    var current = (typeof player.getPlaybackQuality === 'function') ? player.getPlaybackQuality() : 'auto';
                    var available = (typeof player.getAvailableQualityLevels === 'function') ? player.getAvailableQualityLevels() : [];
                    return {
                        current: current,
                        available: available,
                        has4K: available.indexOf('hd2160') !== -1
                    };
                } catch(e) {
                    return null;
                }
            };
        })();
        """,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true
    )

    public func setQuality(_ quality: VideoQuality, in webView: WKWebView) {
        preferredQuality = quality
        let qStr = quality.rawValue
        let js = "window.__mooziacSetQuality && window.__mooziacSetQuality('\(qStr)');"
        webView.evaluateJavaScript(js) { [weak self] _, error in
            if error == nil {
                self?.currentQuality = quality
                self?.is4KActive = (quality == .uhd2160)
                Log.quality.info("Requested quality changed to: \(quality.displayName)")
            }
        }
    }

    /// Applies YouTube Music audio quality preference live to the active WebKit player.
    public func applyMusicAudioQuality(_ quality: MusicAudioQuality, in webView: WKWebView) {
        let range = quality.videoRangePair
        let js = """
        (function() {
            try {
                if (window.location && window.location.hostname.indexOf('music.youtube.com') !== -1) {
                    localStorage.setItem('mooziacPlaybackAudioQuality', '\(quality.legacyStorageValue)');
                    localStorage.setItem('ytmusic_audio_quality', '\(quality.rawValue)');
                }
                window.__mooziacAudioQuality = '\(quality.rawValue)';
                window.__mooziacAudioVideoRange = ['\(range.min)', '\(range.max)'];
                if (typeof window.__mooziacResetAudioQuality === 'function') {
                    window.__mooziacResetAudioQuality();
                }
            } catch(e) {}
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    public func updateFromWeb(current: String, available: [String]) {
        let parsedCurrent = VideoQuality(rawValue: current) ?? .auto
        let parsedAvailable = available.compactMap { VideoQuality(rawValue: $0) }

        self.currentQuality = parsedCurrent
        self.availableQualities = parsedAvailable
        self.is4KAvailable = available.contains("hd2160")
        self.is4KActive = (parsedCurrent == .uhd2160)
    }
}
