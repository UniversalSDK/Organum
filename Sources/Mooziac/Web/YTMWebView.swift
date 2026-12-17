import Foundation
import WebKit
import AppKit

// MARK: - WebPlaybackAudioOutput
/// Keeps WebKit's audio output open across short music playback transitions.
/// When macOS detects that audio playback has paused and the window is occluded/hidden,
/// WebKit revokes the foreground assertion and freezes/suspends the WebContent process (App Nap).
/// This silent 0-gain AudioContext node guarantees WebKit continuously reports active audible media
/// during the 100-300ms gap when songs advance or switch.
enum WebPlaybackAudioOutput {
    static let script = """
    (() => {
        if (window.__mooziacAudioOutput) return;
        let output = null;
        let releaseTimer = null;

        function clearReleaseTimer() {
            if (releaseTimer !== null) clearTimeout(releaseTimer);
            releaseTimer = null;
        }

        function stop() {
            clearReleaseTimer();
            const previous = output;
            output = null;
            if (!previous) return;
            try { previous.source.stop(); } catch (_) {}
            try { previous.source.disconnect(); } catch (_) {}
            try { previous.gain.disconnect(); } catch (_) {}
            try { previous.context.close().catch(() => {}); } catch (_) {}
        }

        function start() {
            const video = document.querySelector('video');
            if (window.__mooziacPlaybackSuppressed || window.__mooziacBlockAutoplay
                || (video && video.webkitCurrentPlaybackTargetIsWireless)) {
                stop();
                return;
            }
            clearReleaseTimer();
            try {
                if (!output) {
                    const context = new AudioContext();
                    output = { context, source: null, gain: null };
                    const source = context.createOscillator();
                    output.source = source;
                    const gain = context.createGain();
                    output.gain = gain;
                    // No media is routed through this graph. Zero gain keeps the
                    // output active without altering DRM playback or its volume.
                    gain.gain.value = 0;
                    source.connect(gain);
                    gain.connect(context.destination);
                    source.start();
                }
                const pending = output;
                pending.context.resume().catch(() => {
                    if (output === pending) stop();
                });
            } catch (_) {
                stop();
            }
        }

        function releaseAfterTransition() {
            if (!output || releaseTimer !== null) return;
            // A failed load or the end of the queue must not leave silent output
            // running indefinitely. Normal transitions finish well within this.
            releaseTimer = setTimeout(stop, 5000);
        }

        function prepare() {
            start();
            releaseAfterTransition();
        }

        function observe(event, handler) {
            document.addEventListener(event, event => {
                const video = event.target;
                if (video && video.tagName === 'VIDEO'
                    && video === document.querySelector('video')) handler(video);
            }, true);
        }

        observe('play', prepare);
        observe('playing', start);
        observe('loadstart', () => {
            if (window.__mooziacAutoplayPending) prepare();
        });
        observe('pause', video => {
            if (!window.__mooziacPlaybackSuppressed && !window.__mooziacBlockAutoplay
                && (video.ended || window.__mooziacAutoplayPending)) {
                releaseAfterTransition();
            } else {
                stop();
            }
        });
        observe('ended', releaseAfterTransition);
        observe('emptied', releaseAfterTransition);
        observe('error', stop);
        observe('webkitcurrentplaybacktargetiswirelesschanged', video => {
            if (video.webkitCurrentPlaybackTargetIsWireless) stop();
            else if (!video.paused) start();
        });
        let currentVideo = document.querySelector('video');
        const mediaObserver = new MutationObserver(() => {
            const video = document.querySelector('video');
            if (video === currentVideo) return;
            currentVideo = video;
            if (video && !video.paused && !video.ended && video.readyState >= 3) start();
            else releaseAfterTransition();
        });
        const targetNode = document.querySelector('ytmusic-player') || document.getElementById('player') || document.body;
        if (targetNode) {
            mediaObserver.observe(targetNode, { childList: true });
        }
        window.addEventListener('pagehide', () => {
            mediaObserver.disconnect();
            stop();
        });
        window.__mooziacAudioOutput = { prepare, stop };
        if (window.__mooziacAutoplayPending) prepare();
    })();
    """

    static let stopScript = "window.__mooziacAudioOutput?.stop();"
    static let prepareScript = "window.__mooziacAudioOutput?.prepare();"
}

class YTMWebViewContainer: NSView, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
    let webView: WKWebView
    private let progressView = NSProgressIndicator()
    private let offlineOverlay = OfflineOverlayView()
    private var hasRestoredInitialPosition = false
    
    private var shouldRestoreSavedTime = false
    private var suppressAutoplayAfterNextLoad = false
    public var autoPlayOnHomeLoad = false

    /// Whether the "stealth" compact-mode CSS (hides video/backgrounds, forces album art
    /// full-screen) is currently applied. Defaults to true to match the mini-player's normal
    /// appearance. MainViewController flips this via setCompactModeEnabled(_:) when the user
    /// expands into / leaves the full browse window. Re-asserted after every navigation finish
    /// so a full page reload (e.g. crash recovery) can't silently reset browse mode back to
    /// stripped-down compact styling.
    private var isCompactModeEnabled = true
    private var isDrawerVideoModeEnabled = false

    public func setCompactModeEnabled(_ enabled: Bool) {
        isCompactModeEnabled = enabled
        if !enabled {
            isDrawerVideoModeEnabled = false
        }
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        webView.pageZoom = enabled ? 1.0 : 0.78
        webView.evaluateJavaScript(
            "window.__mooziacSetCompactMode && window.__mooziacSetCompactMode(\(enabled));",
            completionHandler: nil
        )
        if !enabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
                guard let self, !self.isCompactModeEnabled else { return }
                self.webView.evaluateJavaScript(
                    "window.__mooziacSetCompactMode && window.__mooziacSetCompactMode(false); window.dispatchEvent(new Event('resize'));",
                    completionHandler: nil
                )
            }
        }
    }

    public func setDrawerVideoModeEnabled(_ enabled: Bool) {
        isDrawerVideoModeEnabled = enabled
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        if enabled {
            webView.pageZoom = 1.0
        }
        webView.evaluateJavaScript(
            "window.__mooziacSetDrawerVideoMode && window.__mooziacSetDrawerVideoMode(\(enabled));",
            completionHandler: nil
        )
    }

    public func setVisualDrawerModeEnabled(_ enabled: Bool) {
        setDrawerVideoModeEnabled(enabled)
    }

    // MARK: - WebContent crash recovery state
    private var isRecoveringFromTermination = false
    private var recoveryVideoId = ""
    private var recoveryTime: Double = 0
    private var recoveryResumePlayback = false
    private var recoveryWatchdog: DispatchWorkItem?
    
    public static let expandedPlayerHoldSeekJS = """
    if (!window.__mooziacPlayerBarHoldSeekBound) {
        window.__mooziacPlayerBarHoldSeekBound = true;
        var holdSeekTimer = null;
        var didHoldSeek = false;
        var suppressSkipClickUntil = 0;

        function findSkipButton(e) {
            if (e && e.target && e.target.closest) {
                var direct = e.target.closest('ytmusic-player-bar .next-button, ytmusic-player-bar .previous-button');
                if (direct) return direct;
            }
            if (e && typeof e.composedPath === 'function') {
                var path = e.composedPath();
                var inPlayerBar = false;
                var candidate = null;
                for (var i = 0; i < path.length; i++) {
                    var node = path[i];
                    if (!node || !node.classList) continue;
                    if (!candidate && (node.classList.contains('next-button') || node.classList.contains('previous-button'))) {
                        candidate = node;
                    }
                    if (node.tagName === 'YTMUSIC-PLAYER-BAR') {
                        inPlayerBar = true;
                        break;
                    }
                }
                if (candidate && inPlayerBar) return candidate;
            }
            return null;
        }

        function clearHoldSeekState() {
            if (holdSeekTimer !== null) {
                clearTimeout(holdSeekTimer);
                holdSeekTimer = null;
            }
            if (didHoldSeek) {
                didHoldSeek = false;
                suppressSkipClickUntil = Date.now() + 450;
                try {
                    window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                        event: 'stopHoldSeek'
                    });
                } catch(e) {}
            }
        }

        document.addEventListener('mousedown', function(e) {
            if (e.button !== 0) return;
            var btn = findSkipButton(e);
            if (!btn) return;
            var isNext = !!btn.classList.contains('next-button');
            clearHoldSeekState();
            holdSeekTimer = setTimeout(function() {
                holdSeekTimer = null;
                didHoldSeek = true;
                try {
                    window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                        event: 'startHoldSeek',
                        forward: isNext
                    });
                } catch(err) {}
            }, 340);
        }, true);

        window.addEventListener('mouseup', clearHoldSeekState, true);
        window.addEventListener('blur', clearHoldSeekState, true);
        document.addEventListener('mouseleave', clearHoldSeekState, true);
        document.addEventListener('pointercancel', clearHoldSeekState, true);

        document.addEventListener('click', function(e) {
            if (Date.now() < suppressSkipClickUntil) {
                var btn = findSkipButton(e);
                if (btn) {
                    e.preventDefault();
                    e.stopImmediatePropagation();
                    e.stopPropagation();
                }
            }
        }, true);
    }
    """

    private static func makeWebViewConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.allowsAirPlayForMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = true
        
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        
        if #available(macOS 14.0, *) {
            config.preferences.inactiveSchedulingPolicy = .none
        }
        config.preferences.setValue(false, forKey: "developerExtrasEnabled")
        // Enable WebKit mediaSession so the WebContent process serves as the single
        // macOS Now Playing session in online mode (artwork, artist, next/prev track),
        // while NowPlayingManager activates MPNowPlayingInfoCenter only for offline mode.
        config.preferences.setValue(true, forKey: "mediaSessionEnabled")
        
        // YouTube Ad Shield Bootstrap Script (atDocumentStart, mainFrameOnly):
        // Uses a Function.prototype.toString mask to remain undetected by YouTube's anti-adblock,
        // prunes ad placements recursively from ytInitialPlayerResponse, Response.prototype.json,
        // and JSON.parse, and mutes/skips any fallback ad playback when enabled.
        let initialAdBlock = YouTubeSettings.shared.isAdBlockEnabled ? "true" : "false"
        let adShieldScript = WKUserScript(
            source: """
            (function() {
                'use strict';
                window.__mooziacAdShieldEnabled = \(initialAdBlock);
                try {
                    var _toString = Function.prototype.toString;
                    var _masks = new WeakMap();
                    function mask(hooked, original) { try { _masks.set(hooked, original); } catch(e) {} return hooked; }
                    var patchedToString = function toString() {
                        var orig = _masks.get(this);
                        return _toString.call(orig !== undefined ? orig : this);
                    };
                    mask(patchedToString, _toString);
                    try {
                        Object.defineProperty(Function.prototype, 'toString', {
                            value: patchedToString, writable: true, configurable: true
                        });
                    } catch(e) { Function.prototype.toString = patchedToString; }

                    // Prevent YouTube Music from replacing macOS Next Track (⏭) with Seek +10s (↻10)
                    // in Control Center / Now Playing on long videos or mixes.
                    try {
                        if (navigator.mediaSession && typeof navigator.mediaSession.setActionHandler === 'function') {
                            var _origSetActionHandler = navigator.mediaSession.setActionHandler.bind(navigator.mediaSession);
                            navigator.mediaSession.setActionHandler = mask(function setActionHandler(action, handler) {
                                if (action === 'seekforward' || action === 'seekbackward') {
                                    try { _origSetActionHandler(action, null); } catch(_) {}
                                    return;
                                }
                                return _origSetActionHandler(action, handler);
                            }, _origSetActionHandler);
                        }
                    } catch(e) {}

                    var AD_KEYS = ['adPlacements', 'playerAds', 'adSlots', 'adBreakHeartbeatParams', 'adPlacementConfig', 'adBreakParams', 'playerAdParams'];
                    function pruneObject(o, depth) {
                        if (window.__mooziacAdShieldEnabled === false) return o;
                        if (!o || typeof o !== 'object' || depth > 5) return o;
                        if (Array.isArray(o)) {
                            if (o.length <= 20) {
                                for (var j = 0; j < o.length; j++) {
                                    if (o[j] && typeof o[j] === 'object') {
                                        pruneObject(o[j], depth + 1);
                                    }
                                }
                            }
                            return o;
                        }
                        for (var i = 0; i < AD_KEYS.length; i++) {
                            if (AD_KEYS[i] in o) { try { delete o[AD_KEYS[i]]; } catch(e) { o[AD_KEYS[i]] = undefined; } }
                        }
                        if (o.playerResponse && typeof o.playerResponse === 'object') { pruneObject(o.playerResponse, depth + 1); }
                        if (o.responseContext && typeof o.responseContext === 'object' && o.responseContext.adSignalsInfo) {
                            try { delete o.responseContext.adSignalsInfo; } catch(e) {}
                        }
                        return o;
                    }

                    var _ipr;
                    try {
                        Object.defineProperty(window, 'ytInitialPlayerResponse', {
                            get: function() { return _ipr; },
                            set: function(v) { _ipr = pruneObject(v, 0); },
                            configurable: true
                        });
                    } catch(e) {}

                    if (window.Response && Response.prototype && Response.prototype.json) {
                        var _origJson = Response.prototype.json;
                        var patchedJson = function json() {
                            return _origJson.apply(this, arguments).then(function(data) {
                                return pruneObject(data, 0);
                            });
                        };
                        mask(patchedJson, _origJson);
                        try {
                            Object.defineProperty(Response.prototype, 'json', {
                                value: patchedJson, writable: true, configurable: true
                            });
                        } catch(e) { Response.prototype.json = patchedJson; }
                    }

                    if (typeof JSON !== 'undefined' && JSON.parse) {
                        var _origParse = JSON.parse;
                        var patchedParse = function parse(text, reviver) {
                            var res = _origParse.apply(this, arguments);
                            if (res && typeof res === 'object') {
                                var shouldPrune = true;
                                if (typeof text === 'string') {
                                    shouldPrune = text.length >= 128 && (
                                        text.indexOf('adPlacement') !== -1 ||
                                        text.indexOf('playerAds') !== -1 ||
                                        text.indexOf('adSlots') !== -1 ||
                                        text.indexOf('adSignalsInfo') !== -1 ||
                                        text.indexOf('adBreak') !== -1 ||
                                        text.indexOf('playerAdParams') !== -1
                                    );
                                }
                                if (shouldPrune) {
                                    pruneObject(res, 0);
                                }
                            }
                            return res;
                        };
                        mask(patchedParse, _origParse);
                        try {
                            Object.defineProperty(JSON, 'parse', {
                                value: patchedParse, writable: true, configurable: true
                            });
                        } catch(e) { JSON.parse = patchedParse; }
                    }

                    // Fallback ad skipper/muter in case a video/audio ad still loads
                    var _wasYtmAd = false;
                    var _mutedBeforeYtmAd = false;
                    setInterval(function() {
                        if (window.__mooziacAdShieldEnabled === false) return;
                        try {
                            var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                            var video = document.querySelector('video');
                            if (!player || !video || (video.paused && !_wasYtmAd)) return;
                            var isAd = (player.classList && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting')));
                            if (!isAd && typeof player.getPresentingPlayerType === 'function') {
                                try { if (player.getPresentingPlayerType(true) === 2) isAd = true; } catch(e) {}
                            }
                            if (isAd) {
                                if (!_wasYtmAd) _mutedBeforeYtmAd = video.muted;
                                _wasYtmAd = true;
                                video.muted = true;
                                if (isFinite(video.duration) && video.duration > 0 && video.currentTime < video.duration - 0.25) {
                                    video.currentTime = video.duration - 0.1;
                                }
                                var skips = document.querySelectorAll('.ytp-ad-skip-button-modern, .ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-slot button');
                                for (var k = 0; k < skips.length; k++) {
                                    try { skips[k].click(); } catch(e) {}
                                }
                            } else if (_wasYtmAd) {
                                _wasYtmAd = false;
                                video.muted = _mutedBeforeYtmAd;
                            }
                        } catch(e) {}
                    }, 2000);
                } catch(e) {}
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(adShieldScript)

        // Page Visibility Shield: Prevents YouTube Music from pausing when the menu bar window is dismissed
        let pageVisibilityShieldScript = WKUserScript(
            source: """
            (function() {
                try {
                    if (window.location && window.location.hostname.indexOf('music.youtube.com') !== -1) {
                        // Override standard Page Visibility API properties to always report visible
                        Object.defineProperty(document, 'hidden', { get: function() { return false; }, configurable: true });
                        Object.defineProperty(document, 'visibilityState', { get: function() { return 'visible'; }, configurable: true });
                        Object.defineProperty(document, 'webkitHidden', { get: function() { return false; }, configurable: true });
                        Object.defineProperty(document, 'webkitVisibilityState', { get: function() { return 'visible'; }, configurable: true });
                        
                        // Prevent visibilitychange and blur events from triggering player pause handlers
                        var blockEvent = function(e) {
                            e.stopImmediatePropagation();
                            e.stopPropagation();
                        };
                        window.addEventListener('visibilitychange', blockEvent, true);
                        document.addEventListener('visibilitychange', blockEvent, true);
                        window.addEventListener('webkitvisibilitychange', blockEvent, true);
                        document.addEventListener('webkitvisibilitychange', blockEvent, true);
                    }
                } catch(e) {}
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(pageVisibilityShieldScript)
        
        // Pre-boot Audio Quality Bootstrap Script (atDocumentStart, mainFrameOnly for OAuth safety)
        let initialAudioQ = MusicAudioQuality.current
        let initialRange = initialAudioQ.videoRangePair
        let audioBootstrapScript = WKUserScript(
            source: """
            (function() {
                try {
                    if (window.location && window.location.hostname.indexOf('music.youtube.com') !== -1) {
                        localStorage.setItem('mooziacPlaybackAudioQuality', '\(initialAudioQ.legacyStorageValue)');
                        localStorage.setItem('ytmusic_audio_quality', '\(initialAudioQ.rawValue)');
                        window.__mooziacAudioQuality = '\(initialAudioQ.rawValue)';
                        window.__mooziacAudioVideoRange = ['\(initialRange.min)', '\(initialRange.max)'];
                    }
                } catch(e) {}
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(audioBootstrapScript)

        // MediaSession Shim & Seek Bridge: Prevents YouTube Music errors when native WebKit
        // mediaSession is disabled and ensures seekforward/seekbackward bridge cleanly.
        let mediaSessionShieldScript = WKUserScript(
            source: """
            (function() {
                try {
                    if (!window.MediaMetadata) {
                        window.MediaMetadata = function MediaMetadata(init) {
                            init = init || {};
                            this.title = init.title || '';
                            this.artist = init.artist || '';
                            this.album = init.album || '';
                            this.artwork = Array.isArray(init.artwork) ? init.artwork : [];
                        };
                    }
                    function seekByDelta(delta) {
                        try {
                            var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                            if (player && typeof player.getCurrentTime === 'function' && typeof player.seekTo === 'function') {
                                var dur = (typeof player.getDuration === 'function' ? player.getDuration() : 0) || 0;
                                var curr = player.getCurrentTime() || 0;
                                var target = Math.max(0, dur > 0 ? Math.min(dur, curr + delta) : curr + delta);
                                player.seekTo(target, true);
                                return;
                            }
                            var v = document.querySelector('video');
                            if (v) {
                                var d = v.duration || 0;
                                var c = v.currentTime || 0;
                                v.currentTime = Math.max(0, d > 0 ? Math.min(d, c + delta) : c + delta);
                            }
                        } catch(e) {}
                    }
                    if (!navigator.mediaSession) {
                        var _shim = {
                            metadata: null,
                            playbackState: 'none',
                            setActionHandler: function() {},
                            setPositionState: function() {},
                            setMicrophoneActive: function() {},
                            setCameraActive: function() {},
                            __mooziacShimmed: true
                        };
                        try {
                            Object.defineProperty(navigator, 'mediaSession', {
                                get: function() { return _shim; },
                                configurable: true
                            });
                        } catch(e) {}
                    }
                    var ms = navigator.mediaSession;
                    if (ms && !ms.__mooziacShimmed && !ms.__mooziacWrapped) {
                        var orig = ms.setActionHandler.bind(ms);
                        ms.setActionHandler = function(type, handler) {
                            if (type === 'seekforward') {
                                return orig(type, function(details) {
                                    var offset = (details && details.seekOffset) ? details.seekOffset : 5;
                                    seekByDelta(offset);
                                });
                            }
                            if (type === 'seekbackward') {
                                return orig(type, function(details) {
                                    var offset = (details && details.seekOffset) ? details.seekOffset : 5;
                                    seekByDelta(-offset);
                                });
                            }
                            return orig(type, handler);
                        };
                        try {
                            orig('seekforward', function(details) { seekByDelta((details && details.seekOffset) ? details.seekOffset : 5); });
                            orig('seekbackward', function(details) { seekByDelta(-((details && details.seekOffset) ? details.seekOffset : 5)); });
                        } catch(e) {}
                        ms.__mooziacWrapped = true;
                    }
                } catch(e) {}
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(mediaSessionShieldScript)

        // WebPlaybackAudioOutput: Keeps WebKit audio graph active across short track transitions
        let audioOutputScript = WKUserScript(
            source: WebPlaybackAudioOutput.script,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(audioOutputScript)

        // Stealth sizing: Positioned offscreen at -9999px with standard 640x360 dimensions so YouTube
        // never triggers adaptive bitrate emergency downgrades or buffer throttling.
        //
        // Scoped under `html.mooziac-compact` (toggled via window.__mooziacSetCompactMode, see
        // below) so it only applies while Mooziac is showing its compact mini-player UI. When the
        // user expands into the full "browse" window (MainViewController.setBrowserVisible(true)),
        // the class is removed and YouTube Music's real page — video, backgrounds, clickable song
        // tiles — renders normally instead of being hidden/stripped for the mini player.
        let cssString = """
        html.mooziac-compact #song-video, html.mooziac-compact #player-video,
        html.mooziac-compact .html5-video-player, html.mooziac-compact video {
            position: fixed !important;
            left: -9999px !important;
            top: -9999px !important;
            width: 640px !important;
            height: 360px !important;
            opacity: 0.0001 !important;
            pointer-events: none !important;
            visibility: visible !important;
            z-index: -999 !important;
        }
        html.mooziac-compact #cinematics, html.mooziac-compact .background-gradient,
        html.mooziac-compact #background-gradient,
        html.mooziac-compact paper-ripple, html.mooziac-compact #cinematics-container,
        html.mooziac-compact ytm-cinematics, html.mooziac-compact .ytmusic-browse-response[background-gradient],
        html.mooziac-compact .ytp-ce-element, html.mooziac-compact .ytp-cards-teaser,
        html.mooziac-compact .ytp-chrome-top, html.mooziac-compact .ytp-gradient-top,
        html.mooziac-compact .ytp-gradient-bottom, html.mooziac-compact .annotation,
        html.mooziac-compact .ytp-pause-overlay,
        html.mooziac-compact ytmusic-mealbar-promo-renderer, html.mooziac-compact ytmusic-player-bar-promo-renderer,
        html.mooziac-compact ytmusic-banner-promo-renderer, html.mooziac-compact #player-ads {
            display: none !important;
            visibility: hidden !important;
        }
        html.mooziac-compact * {
            backdrop-filter: none !important;
        }
        html.mooziac-compact #song-image, html.mooziac-compact .song-image {
            display: flex !important;
            visibility: visible !important;
            opacity: 1 !important;
            width: 100% !important;
            height: 100% !important;
            align-items: center !important;
            justify-content: center !important;
            position: relative !important;
        }
        html.mooziac-compact #song-image #img, html.mooziac-compact #song-image img,
        html.mooziac-compact .song-image img {
            display: block !important;
            visibility: visible !important;
            opacity: 1 !important;
            margin: auto !important;
            max-width: 100% !important;
            max-height: 100% !important;
            object-fit: contain !important;
            border-radius: 8px !important;
        }

        /* Drawer Video Mode: view-only isolated video / artwork display in expanded island */
        html.mooziac-drawer-video {
            background: transparent !important;
            overflow: hidden !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
        }
        html.mooziac-drawer-video body {
            background: transparent !important;
            overflow: hidden !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
        }
        html.mooziac-drawer-video ytmusic-app-layout,
        html.mooziac-drawer-video ytmusic-player-page,
        html.mooziac-drawer-video #main-panel,
        html.mooziac-drawer-video ytmusic-player#player,
        html.mooziac-drawer-video #player {
            position: fixed !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            margin: 0 !important;
            padding: 0 !important;
            z-index: 1000 !important;
            background: transparent !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
            pointer-events: none !important;
        }
        html.mooziac-drawer-video #song-video,
        html.mooziac-drawer-video #player-video,
        html.mooziac-drawer-video .html5-video-player {
            position: fixed !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            opacity: 1 !important;
            visibility: visible !important;
            pointer-events: none !important;
            z-index: 1001 !important;
            background: transparent !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
            overflow: hidden !important;
        }
        html.mooziac-drawer-video video {
            position: fixed !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            object-fit: cover !important;
            transform: scale(1.06) !important;
            transform-origin: center center !important;
            opacity: 1 !important;
            visibility: visible !important;
            pointer-events: none !important;
            z-index: 1002 !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
        }
        /* The video player can briefly re-create its scrubber while buffering or
           after a track transition. Hide the progress controls themselves as
           well as the surrounding chrome so they cannot flash through the
           view-only artwork stage. */
        html.mooziac-drawer-video .ytp-progress-bar-container,
        html.mooziac-drawer-video .ytp-progress-bar,
        html.mooziac-drawer-video .ytp-progress-list,
        html.mooziac-drawer-video .ytp-load-progress,
        html.mooziac-drawer-video .ytp-play-progress,
        html.mooziac-drawer-video .ytp-hover-progress,
        html.mooziac-drawer-video .ytp-scrubber-container,
        html.mooziac-drawer-video .ytp-chapter-hover-container,
        html.mooziac-drawer-video video::-webkit-media-controls,
        html.mooziac-drawer-video video::-webkit-media-controls-panel,
        html.mooziac-drawer-video video::-webkit-media-controls-timeline {
            display: none !important;
            visibility: hidden !important;
            opacity: 0 !important;
        }
        html.mooziac-drawer-video #song-image,
        html.mooziac-drawer-video .song-image {
            display: flex !important;
            position: fixed !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            opacity: 1 !important;
            visibility: visible !important;
            pointer-events: none !important;
            z-index: 1000 !important;
            align-items: center !important;
            justify-content: center !important;
            background: transparent !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
        }
        html.mooziac-drawer-video #song-image #img,
        html.mooziac-drawer-video #song-image img,
        html.mooziac-drawer-video .song-image img {
            display: block !important;
            margin: auto !important;
            max-width: 100% !important;
            max-height: 100% !important;
            object-fit: contain !important;
            border-radius: 8px !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
            pointer-events: none !important;
        }
        html.mooziac-drawer-video.mooziac-drawer-has-video #song-image,
        html.mooziac-drawer-video.mooziac-drawer-has-video .song-image {
            display: none !important;
        }
        html.mooziac-drawer-video ytmusic-nav-bar,
        html.mooziac-drawer-video ytmusic-player-bar,
        html.mooziac-drawer-video ytmusic-player-controls,
        html.mooziac-drawer-video ytmusic-player-controls-renderer,
        html.mooziac-drawer-video ytmusic-wiz-player-controls,
        html.mooziac-drawer-video ytmusic-miniplayer,
        html.mooziac-drawer-video #player-controls,
        html.mooziac-drawer-video .player-controls,
        html.mooziac-drawer-video #player ytmusic-player-controls,
        html.mooziac-drawer-video #player ytmusic-player-controls-renderer,
        html.mooziac-drawer-video #player #player-controls,
        html.mooziac-drawer-video #player #controls,
        html.mooziac-drawer-video #player .middle-controls,
        html.mooziac-drawer-video #player .middle-controls-buttons,
        html.mooziac-drawer-video #player [slot="player-controls"],
        html.mooziac-drawer-video #player #hover-elements,
        html.mooziac-drawer-video #player .hover-elements,
        html.mooziac-drawer-video #player .song-media-controls,
        html.mooziac-drawer-video #player #song-media-controls,
        html.mooziac-drawer-video #player .controls-overlay,
        html.mooziac-drawer-video #player ytmusic-menu-renderer,
        html.mooziac-drawer-video #player #play-pause-button,
        html.mooziac-drawer-video #player .play-pause-button,
        html.mooziac-drawer-video #player .previous-button,
        html.mooziac-drawer-video #player .next-button,
        html.mooziac-drawer-video #player .shuffle-button,
        html.mooziac-drawer-video #player .repeat-button,
        html.mooziac-drawer-video #player .top-row-buttons,
        html.mooziac-drawer-video #player .bottom-row-buttons,
        html.mooziac-drawer-video #player #top-row,
        html.mooziac-drawer-video #player #bottom-row,
        html.mooziac-drawer-video #player #scrim,
        html.mooziac-drawer-video #player .scrim,
        html.mooziac-drawer-video #player #overlay,
        html.mooziac-drawer-video #player .overlay,
        html.mooziac-drawer-video ytmusic-guide-renderer,
        html.mooziac-drawer-video #nav-bar-background,
        html.mooziac-drawer-video ytmusic-app-layout > [slot="nav-bar"],
        html.mooziac-drawer-video ytmusic-app-layout > [slot="player-bar"],
        html.mooziac-drawer-video ytmusic-player-page #top-row,
        html.mooziac-drawer-video ytmusic-player-page .top-bar-buttons,
        html.mooziac-drawer-video ytmusic-player-page #action-bar,
        html.mooziac-drawer-video ytmusic-player-page #action-buttons,
        html.mooziac-drawer-video ytmusic-player-page yt-icon-button,
        html.mooziac-drawer-video ytmusic-player-page .collapse-button,
        html.mooziac-drawer-video ytmusic-player-page .fullscreen-button,
        html.mooziac-drawer-video ytmusic-player-page ytmusic-menu-renderer,
        html.mooziac-drawer-video ytmusic-player-page .menu,
        html.mooziac-drawer-video ytmusic-player-page #menu,
        html.mooziac-drawer-video #collapse-button,
        html.mooziac-drawer-video .collapse-button,
        html.mooziac-drawer-video .dropdown-button,
        html.mooziac-drawer-video #dropdown-button,
        html.mooziac-drawer-video ytmusic-player > *:not(#song-image):not(#song-video):not(#player-video):not(.html5-video-player):not(video),
        html.mooziac-drawer-video #player > *:not(#song-image):not(#song-video):not(#player-video):not(.html5-video-player):not(video),
        html.mooziac-drawer-video .ytp-chrome-top,
        html.mooziac-drawer-video .ytp-chrome-bottom,
        html.mooziac-drawer-video .ytp-gradient-top,
        html.mooziac-drawer-video .ytp-gradient-bottom,
        html.mooziac-drawer-video .ytp-pause-overlay,
        html.mooziac-drawer-video .ytp-ce-element,
        html.mooziac-drawer-video .ytp-cards-teaser,
        html.mooziac-drawer-video #player-ads,
        html.mooziac-drawer-video ytmusic-mealbar-promo-renderer,
        html.mooziac-drawer-video #side-panel,
        html.mooziac-drawer-video #cinematics,
        html.mooziac-drawer-video .background-gradient,
        html.mooziac-drawer-video #background-gradient {
            display: none !important;
            visibility: hidden !important;
            pointer-events: none !important;
            opacity: 0 !important;
        }

        /* Expanded Tray Browser Mode: Airy macOS Liquid Glass + Dense Layout + Interactive Scrub Bar */
        html.mooziac-expanded,
        html.mooziac-expanded body {
            background: transparent !important;
            --ytmusic-background: transparent !important;
            --yt-spec-base-background: transparent !important;
            --yt-spec-general-background-a: transparent !important;
            --yt-spec-raised-background: rgba(255, 255, 255, 0.08) !important;
            --yt-spec-menu-background: rgba(28, 30, 40, 0.92) !important;
            --yt-spec-10-percent-layer: rgba(255, 255, 255, 0.11) !important;
        }
        html.mooziac-expanded body::before {
            content: "";
            position: fixed;
            inset: 0;
            z-index: -1;
            pointer-events: none;
            background:
                radial-gradient(960px 540px at 18% 0%, rgba(245, 211, 108, 0.07), transparent 62%),
                radial-gradient(840px 540px at 88% 100%, rgba(98, 132, 210, 0.10), transparent 60%),
                linear-gradient(180deg, rgba(16, 18, 26, 0.22) 0%, rgba(10, 12, 18, 0.42) 100%);
        }
        html.mooziac-expanded ytmusic-app,
        html.mooziac-expanded ytmusic-app-layout,
        html.mooziac-expanded ytmusic-browse-response,
        html.mooziac-expanded ytmusic-search-page,
        html.mooziac-expanded ytmusic-player-page,
        html.mooziac-expanded #nav-bar-background,
        html.mooziac-expanded #background-gradient,
        html.mooziac-expanded .background-gradient,
        html.mooziac-expanded #header.ytmusic-browse-response {
            background: transparent !important;
            background-image: none !important;
        }
        /* Softly dissolve YouTube Music's top ambient artwork so its bottom edge never forms a hard horizontal cut */
        html.mooziac-expanded ytmusic-fullbleed-thumbnail-renderer {
            -webkit-mask-image: linear-gradient(to bottom, rgba(0,0,0,0.72) 0%, rgba(0,0,0,0.34) 52%, rgba(0,0,0,0) 100%) !important;
            mask-image: linear-gradient(to bottom, rgba(0,0,0,0.72) 0%, rgba(0,0,0,0.34) 52%, rgba(0,0,0,0) 100%) !important;
            opacity: 0.72 !important;
            pointer-events: none !important;
        }
        html.mooziac-expanded ytmusic-nav-bar {
            background: rgba(14, 16, 24, 0.22) !important;
            border-bottom: 1px solid rgba(255, 255, 255, 0.07) !important;
        }
        html.mooziac-expanded ytmusic-guide-renderer,
        html.mooziac-expanded #guide-wrapper,
        html.mooziac-expanded ytmusic-app-layout[is-bauhaus-sidenav-enabled] #mini-guide-background {
            background: rgba(14, 16, 24, 0.26) !important;
            border-right: 1px solid rgba(255, 255, 255, 0.07) !important;
        }
        html.mooziac-expanded ytmusic-browse-response #contents {
            padding-right: 10px !important;
        }
        html.mooziac-expanded #player-bar-background {
            background: transparent !important;
        }
        html.mooziac-expanded ytmusic-search-box .search-container,
        html.mooziac-expanded ytmusic-search-box .search-box {
            border-radius: 999px !important;
            background: rgba(255, 255, 255, 0.08) !important;
            border: 1px solid rgba(255, 255, 255, 0.12) !important;
        }
        html.mooziac-expanded ytmusic-chip-cloud-chip-renderer a {
            border-radius: 999px !important;
            background: rgba(255, 255, 255, 0.09) !important;
            border: 1px solid rgba(255, 255, 255, 0.10) !important;
        }
        html.mooziac-expanded ytmusic-two-row-item-renderer .image-wrapper,
        html.mooziac-expanded ytmusic-two-row-item-renderer img,
        html.mooziac-expanded ytmusic-responsive-list-item-renderer .thumbnail,
        html.mooziac-expanded ytmusic-responsive-list-item-renderer img,
        html.mooziac-expanded ytmusic-player-bar .thumbnail-image-wrapper,
        html.mooziac-expanded ytmusic-player-bar img.image {
            border-radius: 10px !important;
        }
        html.mooziac-expanded ytmusic-responsive-list-item-renderer {
            border-radius: 10px !important;
            transition: background-color 0.15s ease !important;
        }
        html.mooziac-expanded ytmusic-responsive-list-item-renderer:hover {
            background: rgba(255, 255, 255, 0.07) !important;
        }
        html.mooziac-expanded ytmusic-app-layout {
            --ytmusic-player-bar-height: 72px !important;
        }
        /* Ensure ONLY ONE primary bottom player bar is visible in expanded mode */
        html.mooziac-expanded.mooziac-has-primary-bar ytmusic-player-bar:not(.mooziac-primary-player-bar) {
            display: none !important;
            visibility: hidden !important;
            opacity: 0 !important;
            pointer-events: none !important;
        }
        html.mooziac-expanded ytmusic-app-layout > ytmusic-player-bar:first-of-type,
        html.mooziac-expanded ytmusic-player-bar.mooziac-primary-player-bar {
            display: grid !important;
            visibility: visible !important;
            opacity: 1 !important;
            position: fixed !important;
            left: 0 !important;
            right: 0 !important;
            bottom: 0 !important;
            width: 100% !important;
            height: 72px !important;
            min-height: 72px !important;
            transform: none !important;
            z-index: 999 !important;
            overflow: visible !important;
            background: rgba(18, 20, 28, 0.94) !important;
            border-top: 1px solid rgba(255, 255, 255, 0.14) !important;
        }
        html.mooziac-expanded ytmusic-player-bar.mooziac-primary-player-bar #left-controls,
        html.mooziac-expanded ytmusic-player-bar.mooziac-primary-player-bar .left-controls,
        html.mooziac-expanded ytmusic-player-bar.mooziac-primary-player-bar .middle-controls,
        html.mooziac-expanded ytmusic-player-bar.mooziac-primary-player-bar .right-controls,
        html.mooziac-expanded ytmusic-player-bar.mooziac-primary-player-bar #play-pause-button {
            visibility: visible !important;
            opacity: 1 !important;
        }
        /* Make bottom progress bar easy to click and drag directly at any time */
        html.mooziac-expanded ytmusic-player-bar #progress-bar {
            --paper-slider-height: 4px !important;
            --paper-slider-active-color: #f5d36c !important;
            --paper-slider-knob-color: #f5d36c !important;
            --paper-slider-knob-start-color: #f5d36c !important;
            position: absolute !important;
            top: -13px !important;
            left: 0 !important;
            right: 0 !important;
            width: 100% !important;
            height: 26px !important;
            margin: 0 !important;
            padding: 0 !important;
            cursor: pointer !important;
            z-index: 1001 !important;
            pointer-events: auto !important;
            display: block !important;
            opacity: 1 !important;
        }
        html.mooziac-expanded ytmusic-player-bar #progress-bar #sliderBar {
            height: 26px !important;
            width: 100% !important;
            pointer-events: auto !important;
        }
        html.mooziac-expanded ytmusic-player-bar #progress-bar #progressContainer {
            height: 4px !important;
            border-radius: 999px !important;
            background: rgba(255, 255, 255, 0.22) !important;
            transition: height 0.12s ease !important;
        }
        html.mooziac-expanded ytmusic-player-bar #progress-bar:hover #progressContainer {
            height: 6px !important;
        }
        html.mooziac-expanded ytmusic-player-bar #progress-bar #primaryProgress {
            background: linear-gradient(90deg, #e5c158, #ffe58f) !important;
            border-radius: 999px !important;
        }
        html.mooziac-expanded ytmusic-player-bar #progress-bar #sliderKnob {
            opacity: 0.94 !important;
            transform: scale(0.9) !important;
            transition: transform 0.12s ease, opacity 0.12s ease !important;
        }
        html.mooziac-expanded ytmusic-player-bar #progress-bar:hover #sliderKnob {
            opacity: 1 !important;
            transform: scale(1.18) !important;
        }
        html.mooziac-expanded ytmusic-mealbar-promo-renderer,
        html.mooziac-expanded ytmusic-banner-promo-renderer,
        html.mooziac-expanded #player-ads {
            display: none !important;
        }
        html.mooziac-expanded ::-webkit-scrollbar {
            width: 6px;
            height: 6px;
        }
        html.mooziac-expanded ::-webkit-scrollbar-thumb {
            background: rgba(255, 255, 255, 0.20);
            border-radius: 999px;
        }
        html.mooziac-expanded ::-webkit-scrollbar-track {
            background: transparent;
        }
        """
        // JSON-encode the CSS so the injected JS string literal is always valid
        // (multi-line CSS embedded directly would break the script).
        let cssJSON: String
        do {
            let data = try JSONEncoder().encode(cssString)
            cssJSON = String(data: data, encoding: .utf8) ?? "\"\""
        } catch {
            Log.web.error("Failed to encode custom CSS string: \(error.localizedDescription)")
            cssJSON = "\"\""
        }
        let cssScript = WKUserScript(
            source: """
            var style = document.createElement('style');
            style.innerHTML = \(cssJSON);
            (document.head || document.documentElement).appendChild(style);
            // Default to compact mode on every fresh document load; native code calls
            // window.__mooziacSetCompactMode(false) right after if the browse window is
            // already open (e.g. recovering from a WebContent crash while browsing).
            document.documentElement.classList.add('mooziac-compact');
            window.__mooziacSyncPlayerBars = function() {
                try {
                    var bars = Array.prototype.slice.call(document.querySelectorAll('ytmusic-player-bar'));
                    if (!bars.length) return;
                    var primary = document.querySelector('ytmusic-app-layout > ytmusic-player-bar') || bars[0];
                    bars.forEach(function(b) {
                        if (b === primary) {
                            b.classList.add('mooziac-primary-player-bar');
                            if (b.hasAttribute('hidden')) b.removeAttribute('hidden');
                        } else {
                            b.classList.remove('mooziac-primary-player-bar');
                        }
                    });
                    document.documentElement.classList.add('mooziac-has-primary-bar');
                } catch(_) {}
            };
            window.__mooziacSetCompactMode = function(enabled) {
                document.documentElement.classList.toggle('mooziac-compact', !!enabled);
                document.documentElement.classList.toggle('mooziac-expanded', !enabled);
                if (!enabled) {
                    document.documentElement.classList.remove('mooziac-drawer-video');
                    document.documentElement.classList.remove('mooziac-drawer-has-video');
                    window.__mooziacSyncPlayerBars();
                    try {
                        window.dispatchEvent(new Event('resize'));
                    } catch(_) {}
                }
            };
            setTimeout(window.__mooziacSyncPlayerBars, 400);
            function checkDrawerVideo() {
                if (!document.documentElement.classList.contains('mooziac-drawer-video')) return;
                const video = document.querySelector('video');
                if (video) {
                    if (video.videoWidth > 0 && video.videoHeight > 0) {
                        document.documentElement.classList.add('mooziac-drawer-has-video');
                    } else if (video.readyState >= 2 && video.videoWidth === 0) {
                        document.documentElement.classList.remove('mooziac-drawer-has-video');
                    }
                }
            }
            window.__mooziacSetDrawerVideoMode = function(enabled) {
                if (enabled) {
                    document.documentElement.classList.remove('mooziac-compact');
                    document.documentElement.classList.remove('mooziac-expanded');
                    document.documentElement.classList.add('mooziac-drawer-video');
                    checkDrawerVideo();
                } else {
                    document.documentElement.classList.remove('mooziac-drawer-video');
                    document.documentElement.classList.remove('mooziac-drawer-has-video');
                }
            };
            ['loadedmetadata', 'loadeddata', 'canplay', 'playing', 'timeupdate', 'resize'].forEach(function(evt) {
                document.addEventListener(evt, function(event) {
                    if (event.target && event.target.tagName === 'VIDEO') {
                        checkDrawerVideo();
                    }
                }, true);
            });
            if (!window.__mooziacProgressScrubberBound) {
                window.__mooziacProgressScrubberBound = true;
                var draggingProgressBar = null;
                function scrubBarAtClientX(bar, clientX) {
                    if (!bar) return;
                    var track = bar.querySelector('#sliderBar') || bar.querySelector('#sliderContainer') || bar;
                    var rect = track.getBoundingClientRect();
                    if (!rect || rect.width <= 0) return;
                    var ratio = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
                    var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    var v = document.querySelector('video');
                    var dur = 0;
                    try {
                        if (player && typeof player.getDuration === 'function') dur = player.getDuration() || 0;
                    } catch(e) {}
                    if ((!dur || !isFinite(dur)) && v && isFinite(v.duration)) dur = v.duration;
                    if (!dur || !isFinite(dur)) dur = Number(bar.getAttribute('aria-valuemax') || bar.max || 0);
                    if (dur > 0) {
                        var targetSec = ratio * dur;
                        try {
                            if (player && typeof player.seekTo === 'function') player.seekTo(targetSec, true);
                        } catch(e) {}
                        try {
                            if (v && isFinite(v.duration) && v.duration > 0) v.currentTime = targetSec;
                        } catch(e) {}
                        try {
                            bar.value = targetSec;
                            bar.setAttribute('aria-valuenow', String(Math.round(targetSec)));
                        } catch(e) {}
                    }
                }
                document.addEventListener('mousedown', function(e) {
                    if (e.button !== 0 || !e.target || !e.target.closest) return;
                    var bar = e.target.closest('ytmusic-player-bar #progress-bar');
                    if (!bar) return;
                    draggingProgressBar = bar;
                    scrubBarAtClientX(bar, e.clientX);
                    e.preventDefault();
                    e.stopPropagation();
                }, true);
                document.addEventListener('mousemove', function(e) {
                    if (!draggingProgressBar) return;
                    scrubBarAtClientX(draggingProgressBar, e.clientX);
                    e.preventDefault();
                    e.stopPropagation();
                }, true);
                document.addEventListener('mouseup', function(e) {
                    if (!draggingProgressBar) return;
                    scrubBarAtClientX(draggingProgressBar, e.clientX);
                    draggingProgressBar = null;
                    e.preventDefault();
                    e.stopPropagation();
                }, true);
                document.addEventListener('click', function(e) {
                    if (e.target && e.target.closest && e.target.closest('ytmusic-player-bar #progress-bar')) {
                        e.stopPropagation();
                    }
                }, true);
            }
            \(expandedPlayerHoldSeekJS)
            """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(cssScript)
        return config
    }

    override init(frame frameRect: NSRect) {
        URLCache.shared.memoryCapacity = 512 * 1024
        URLCache.shared.diskCapacity = 2 * 1024 * 1024

        let config = Self.makeWebViewConfiguration()
        self.webView = WKWebView(frame: .zero, configuration: config)
        self.webView.customUserAgent = YTMWebViewContainer.userAgent

        super.init(frame: frameRect)

        config.websiteDataStore.httpCookieStore.add(self)
        applyContentRules(to: self.webView)

        setupViews()
        setupWebView()
        
        NotificationCenter.default.addObserver(forName: NSNotification.Name("YTM_reloadWebView"), object: nil, queue: .main) { [weak self] _ in
            self?.reloadPlayerEngine()
        }
        
        NotificationCenter.default.addObserver(forName: NetworkMonitor.statusChangedNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            let isReachable = note.userInfo?["isReachable"] as? Bool ?? true
            self.offlineOverlay.updateNetworkState(isReachable: isReachable)
            if !isReachable {
                self.showOfflineOverlay()
            }
        }
        
        NotificationCenter.default.addObserver(forName: NetworkMonitor.reconnectedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Log.web.info("Reconnected to network, auto-reloading webview")
            self.hideOfflineOverlay()
            if !NowPlayingManager.shared.currentState.isPlaying || NowPlayingManager.shared.isWithinWakeSuppressionWindow() {
                self.suppressAutoplayAfterNextLoad = true
            }
            self.reloadPlayerEngine()
        }

        NotificationCenter.default.addObserver(forName: YouTubeSettings.adBlockDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.syncAdShieldRuntimeFlag()
        }

        NotificationCenter.default.addObserver(forName: MusicAudioQuality.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            YouTubeQualityManager.shared.applyMusicAudioQuality(.current, in: self.webView)
        }

        NotificationCenter.default.addObserver(forName: LikedSongsManager.signInStatusChangedNotification, object: nil, queue: .main) { [weak self] _ in
            if LikedSongsManager.shared.isSignedIn {
                YouTubeSettings.shared.applySignedInDefaultsIfNeeded()
            } else {
                YouTubeSettings.shared.restoreAdBlockDefaultOnSignOutIfNeeded()
            }
            self?.syncAdShieldRuntimeFlag()
        }
    }

    private var compiledBlockRuleList: WKContentRuleList?

    private func applyContentRules(to targetWebView: WKWebView) {
        let blockRules = """
        [
            { "trigger": { "url-filter": ".*google-analytics\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*doubleclick\\\\.net.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*googletagmanager\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*googleadservices\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*googlesyndication\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*googletagservices\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*mobileads\\\\.google\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*adsafeprotected\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*scorecardresearch\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*quantserve\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*\\\\.youtube\\\\.com/pagead/.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*\\\\.youtube\\\\.com/api/stats/ads.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*\\\\.youtube\\\\.com/ptracking.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } }
        ]
        """

        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "YTMBlockRules", encodedContentRuleList: blockRules) { [weak self, weak targetWebView] ruleList, _ in
            guard let self = self, let targetWebView = targetWebView, let ruleList = ruleList else { return }
            self.compiledBlockRuleList = ruleList
            if YouTubeSettings.shared.isAdBlockEnabled {
                targetWebView.configuration.userContentController.add(ruleList)
            }
        }
    }

    public func loadGoogleSignIn() {
        loadGoogleLogin()
    }

    public func openChannelSwitcher() {
        if let url = URL(string: "https://music.youtube.com/channel_switcher") {
            webView.load(URLRequest(url: url))
        }
    }

    private func syncAdShieldRuntimeFlag() {
        let enabled = YouTubeSettings.shared.isAdBlockEnabled
        if let ruleList = compiledBlockRuleList {
            let ucc = webView.configuration.userContentController
            ucc.remove(ruleList)
            if enabled {
                ucc.add(ruleList)
            }
        }
        webView.evaluateJavaScript("window.__mooziacAdShieldEnabled = \(enabled ? "true" : "false");", completionHandler: nil)
    }
    
    deinit {
        webView.configuration.websiteDataStore.httpCookieStore.remove(self)
    }
    
    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        LikedSongsManager.shared.refreshSignInStatus()
        if LikedSongsManager.shared.isSignedIn {
            YouTubeSettings.shared.applySignedInDefaultsIfNeeded()
        } else {
            YouTubeSettings.shared.restoreAdBlockDefaultOnSignOutIfNeeded()
        }
    }
    
    public func loadMusicHome(autoPlayRandom: Bool = false) {
        self.autoPlayOnHomeLoad = autoPlayRandom
        if let defaultUrl = URL(string: "https://music.youtube.com/") {
            Log.web.info("Navigating to music site: \(defaultUrl.absoluteString)")
            webView.load(URLRequest(url: defaultUrl))
        }
    }
    
    public func reloadPlayerEngine(forceHome: Bool = false) {
        NowPlayingManager.shared.switchToOnlineMode()
        if !NowPlayingManager.shared.currentState.isPlaying || NowPlayingManager.shared.isWithinWakeSuppressionWindow() {
            suppressAutoplayAfterNextLoad = true
        }
        let currentUrl = webView.url?.absoluteString ?? ""
        if forceHome || !currentUrl.contains("music.youtube.com") {
            loadMusicHome()
        } else {
            webView.reload()
        }
    }
    
    public func playRandomTrackOnMusicSite() {
        let js = """
        (function() {
            function triggerClick(element) {
                if (!element) return false;
                try {
                    element.scrollIntoView({ behavior: 'instant', block: 'center' });
                    var opts = { bubbles: true, cancelable: true, view: window };
                    element.dispatchEvent(new MouseEvent('mousedown', opts));
                    element.dispatchEvent(new MouseEvent('mouseup', opts));
                    element.dispatchEvent(new MouseEvent('click', opts));
                    if (typeof element.click === 'function') { element.click(); }
                    return true;
                } catch(e) {
                    try { element.click(); return true; } catch(err) { return false; }
                }
            }

            function findAndPlayRandom() {
                var playBtns = Array.from(document.querySelectorAll(
                    'ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer #button, ' +
                    'ytmusic-two-row-item-renderer ytmusic-play-button-renderer #button, ' +
                    'ytmusic-card-shelf-renderer ytmusic-play-button-renderer #button, ' +
                    'ytmusic-shelf-renderer ytmusic-play-button-renderer #button, ' +
                    'ytmusic-item-section-renderer ytmusic-play-button-renderer #button, ' +
                    'ytmusic-carousel-shelf-basic-header-renderer ytmusic-play-button-renderer #button, ' +
                    'ytmusic-play-button-renderer #button, ' +
                    'ytmusic-play-button-renderer, ' +
                    '.play-button'
                )).filter(function(el) {
                    return (el.offsetWidth > 0 || el.offsetHeight > 0 || el.offsetParent !== null);
                });

                if (playBtns.length > 0) {
                    var idx = Math.floor(Math.random() * playBtns.length);
                    if (triggerClick(playBtns[idx])) return true;
                }

                var links = Array.from(document.querySelectorAll(
                    'ytmusic-responsive-list-item-renderer a.yt-simple-endpoint, ' +
                    'ytmusic-two-row-item-renderer a.yt-simple-endpoint, ' +
                    'a[href*="watch?v="]'
                )).filter(function(el) {
                    return (el.offsetWidth > 0 || el.offsetHeight > 0 || el.offsetParent !== null);
                });

                if (links.length > 0) {
                    var lIdx = Math.floor(Math.random() * links.length);
                    if (triggerClick(links[lIdx])) return true;
                }

                return false;
            }

            var attempts = 0;
            var timer = setInterval(function() {
                attempts++;
                if (findAndPlayRandom() || attempts > 20) {
                    clearInterval(timer);
                }
            }, 250);
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        webView.translatesAutoresizingMaskIntoConstraints = false
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.style = .bar
        progressView.isIndeterminate = false
        progressView.isHidden = true
        
        offlineOverlay.translatesAutoresizingMaskIntoConstraints = false
        offlineOverlay.isHidden = true
        offlineOverlay.onRetry = { [weak self] in
            self?.webView.reload()
        }
        
        addSubview(webView)
        addSubview(offlineOverlay)
        addSubview(progressView)
        
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            
            offlineOverlay.topAnchor.constraint(equalTo: topAnchor),
            offlineOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            offlineOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            offlineOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            
            progressView.topAnchor.constraint(equalTo: topAnchor),
            progressView.leadingAnchor.constraint(equalTo: leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 3)
        ])
    }
    
    private var videoToRestoreOnLaunch = ""
    
    private func setupWebView() {
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.underPageBackgroundColor = .clear
        
        NowPlayingManager.shared.attach(to: webView)
        
        var targetVideoId = UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? ""
        var targetUrlStr: String? = nil
        
        if let savedUrlStr = UserDefaults.standard.string(forKey: "YTM_lastUrl"),
           !savedUrlStr.isEmpty,
           savedUrlStr.contains("music.youtube.com") && savedUrlStr.contains("watch?v=") {
            targetUrlStr = savedUrlStr
            if targetVideoId.isEmpty, let match = savedUrlStr.components(separatedBy: "v=").last?.components(separatedBy: "&").first {
                targetVideoId = match
            }
        } else if !targetVideoId.isEmpty {
            targetUrlStr = "https://music.youtube.com/watch?v=\(targetVideoId)&list=RDAMVM\(targetVideoId)"
        }
        self.videoToRestoreOnLaunch = targetVideoId
        
        if let finalUrlStr = targetUrlStr, let url = URL(string: finalUrlStr) {
            Log.web.info("Restoring last playing session track: \(url.absoluteString)")
            shouldRestoreSavedTime = true
            if !NowPlayingManager.shared.isAutoPlayOnLaunchEnabled || NowPlayingManager.shared.isWithinWakeSuppressionWindow() {
                suppressAutoplayAfterNextLoad = true
            }
            webView.load(URLRequest(url: url))
        } else if let defaultUrl = URL(string: "https://music.youtube.com/") {
            shouldRestoreSavedTime = false
            UserDefaults.standard.set(0.0, forKey: "YTM_lastTime")
            webView.load(URLRequest(url: defaultUrl))
        }
    }
    
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        progressView.isHidden = false
        progressView.doubleValue = 0.2
        // A real (non-SPA) navigation is starting, so any previously-focused
        // input is gone. Reset the flag so Space doesn't stay locked out of
        // Play/Pause if a focusout was never fired for the old document.
        NowPlayingManager.shared.isWebTextFieldFocused = false
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if suppressAutoplayAfterNextLoad || NowPlayingManager.shared.isWithinWakeSuppressionWindow() {
            let suppressJS = """
            (function() {
                window.__mooziacAutoplayPending = false;
                window.__mooziacPlaybackSuppressed = true;
                window.__mooziacBlockAutoplay = true;
                window.__mooziacWakeSuppressUntil = Math.max(window.__mooziacWakeSuppressUntil || 0, Date.now() + 8000);
            })();
            """
            webView.evaluateJavaScript(suppressJS, completionHandler: nil)
        }
    }
    
    public func selectSongTab() {
        let js = """
        (function() {
            try {
                // Dismiss any promo / upsell dialogs that pause playback
                var dismissBtns = document.querySelectorAll(
                    'ytmusic-mealbar-promo-renderer #dismiss-button button, ' +
                    'ytmusic-dialog #dismiss-button button, ' +
                    'ytmusic-you-there-renderer #button, ' +
                    'tp-yt-paper-dialog #dismiss-button'
                );
                for (var i = 0; i < dismissBtns.length; i++) {
                    if (dismissBtns[i]) dismissBtns[i].click();
                }
            } catch(e) {}
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        progressView.doubleValue = 1.0
        // Re-assert the current compact/browse mode: the injected script defaults every fresh
        // document to compact styling, which would incorrectly re-strip the page if this
        // navigation happened while the user already had the browse window open.
        if isDrawerVideoModeEnabled {
            setDrawerVideoModeEnabled(true)
        } else {
            setCompactModeEnabled(isCompactModeEnabled)
        }
        LikedSongsManager.shared.refreshSignInStatus()
        if LikedSongsManager.shared.isSignedIn {
            YouTubeSettings.shared.applySignedInDefaultsIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                let identJS = "(window.ytcfg && window.ytcfg.get && (window.ytcfg.get('USER_DISPLAY_NAME') || window.ytcfg.get('ACCOUNT_NAME'))) || ''"
                self?.webView.evaluateJavaScript(identJS) { res, _ in
                    if let name = res as? String, !name.isEmpty {
                        AccountSessionManager.shared.updateDisplayIdentity(name)
                    }
                }
            }
        } else {
            YouTubeSettings.shared.restoreAdBlockDefaultOnSignOutIfNeeded()
        }
        syncAdShieldRuntimeFlag()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.progressView.isHidden = true
        }
        hideOfflineOverlay()
        
        let currentUrl = webView.url?.absoluteString ?? ""
        if currentUrl.contains("myaccount.google.com") {
            Log.web.info("Landed on myaccount.google.com; returning to music site")
            loadMusicHome()
            return
        }
        
        selectSongTab()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.selectSongTab()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.selectSongTab()
        }
        
        if StatusItemManager.shared?.currentMode == .youtube {
            autoPlayOnHomeLoad = false
            webView.evaluateJavaScript("""
                window.__mooziacAutoplayPending = false;
                window.__mooziacPlaybackSuppressed = true;
                window.__mooziacBlockAutoplay = true;
                try {
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.pauseVideo === 'function') p.pauseVideo();
                } catch(e) {}
                try {
                    var v = document.querySelector('video');
                    if (v && !v.paused) v.pause();
                } catch(e) {}
            """, completionHandler: nil)
            if #available(macOS 12.0, *) {
                webView.pauseAllMediaPlayback()
            }
            return
        }

        if autoPlayOnHomeLoad && currentUrl.contains("music.youtube.com") {
            autoPlayOnHomeLoad = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.playRandomTrackOnMusicSite()
            }
        }
        
        if currentUrl.contains("search?q=") {
            webView.evaluateJavaScript(MainViewController.safeSearchAutoPlayJS, completionHandler: nil)
        }
        
        if !hasRestoredInitialPosition {
            hasRestoredInitialPosition = true
            if shouldRestoreSavedTime {
                shouldRestoreSavedTime = false
                let savedTime = UserDefaults.standard.double(forKey: "YTM_lastTime")
                let vid = videoToRestoreOnLaunch
                let autoPlayPref = NowPlayingManager.shared.isAutoPlayOnLaunchEnabled
                let wakeBlocked = NowPlayingManager.shared.isWithinWakeSuppressionWindow()
                let shouldResume = autoPlayPref && !wakeBlocked
                if !shouldResume {
                    suppressAutoplayAfterNextLoad = false
                    if #available(macOS 12.0, *) {
                        webView.pauseAllMediaPlayback()
                    }
                }
                webView.evaluateJavaScript(buildRestorePlaybackJS(videoId: vid, targetTime: savedTime, resume: shouldResume), completionHandler: nil)
            }
        }
        
        if isRecoveringFromTermination {
            let vid = recoveryVideoId
            let time = recoveryTime
            let resume = recoveryResumePlayback
            isRecoveringFromTermination = false
            recoveryWatchdog?.cancel()
            recoveryWatchdog = nil
            Log.web.info("Recovery: WebView reloaded; re-applying last known track (video=\(vid)) at time \(time)s (resumePlayback=\(resume))")
            NowPlayingManager.shared.markTerminationRecoveryComplete()
            webView.evaluateJavaScript(buildRestorePlaybackJS(videoId: vid, targetTime: time, resume: resume), completionHandler: nil)
            Log.web.info("Recovery complete: player restored to normal working state")
        } else if suppressAutoplayAfterNextLoad || NowPlayingManager.shared.isWithinWakeSuppressionWindow() {
            suppressAutoplayAfterNextLoad = false
            NowPlayingManager.shared.enforcePausedStateOnWake()
            if #available(macOS 12.0, *) {
                webView.pauseAllMediaPlayback()
            }
        }
    }
    
    // Reuses the existing launch-time restore mechanism (cue/seek to last known
    // position and enforce playback state). `resume` keeps the original cold-start
    // behavior (pause) while allowing crash recovery to resume an active session.
    private func buildRestorePlaybackJS(videoId: String, targetTime: Double, resume: Bool) -> String {
        let resumeFlag = resume ? "true" : "false"
        return """
        (function() {
            var targetVideoId = "\(videoId)";
            var targetTime = \(targetTime);
            var resumePlayback = \(resumeFlag);
            if (resumePlayback) {
                window.__mooziacAutoplayPending = true;
                window.__mooziacPlaybackSuppressed = false;
                window.__mooziacBlockAutoplay = false;
                window.__mooziacWakeSuppressUntil = 0;
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                    window.__mooziacAudioOutput.prepare();
                }
            } else {
                window.__mooziacAutoplayPending = false;
                window.__mooziacPlaybackSuppressed = true;
                window.__mooziacBlockAutoplay = true;
                window.__mooziacWakeSuppressUntil = Math.max(window.__mooziacWakeSuppressUntil || 0, Date.now() + 8000);
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.stop === 'function') {
                    window.__mooziacAudioOutput.stop();
                }
            }
            var attempts = 0;
            function enforceSong() {
                try {
                    var toggle = document.querySelector('ytmusic-av-toggle');
                    if (!toggle) return;
                    var mode = toggle.getAttribute('playback-mode') || '';
                    if (mode === 'OMV_PREFERRED') {
                        var songBtn = toggle.querySelector('button.song-button');
                        if (songBtn) songBtn.click();
                    }
                } catch(e) {}
            }
            var timer = setInterval(function() {
                attempts++;
                try {
                    var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (player) {
                        if (typeof player.cueVideoById === 'function' && targetVideoId) {
                            var currentVid = (typeof player.getVideoData === 'function' && player.getVideoData()) ? player.getVideoData().video_id : '';
                            if (currentVid !== targetVideoId) {
                                player.cueVideoById(targetVideoId, targetTime);
                                if (resumePlayback) { if (typeof player.playVideo === 'function') { player.playVideo(); } }
                                else { if (typeof player.pauseVideo === 'function') { player.pauseVideo(); } }
                                enforceSong();
                                clearInterval(timer);
                                return;
                            }
                        }
                        if (typeof player.seekTo === 'function') {
                            if (targetTime > 2.0) {
                                player.seekTo(targetTime, true);
                            }
                            if (resumePlayback) { if (typeof player.playVideo === 'function') { player.playVideo(); } }
                            else { if (typeof player.pauseVideo === 'function') { player.pauseVideo(); } }
                            enforceSong();
                            clearInterval(timer);
                            return;
                        }
                    }
                    var video = document.querySelector('video');
                    if (video && video.readyState >= 1) {
                        if (targetTime > 2.0) {
                            video.currentTime = targetTime;
                        }
                        if (resumePlayback) { if (video.paused) video.play(); }
                        else { video.pause(); }
                        enforceSong();
                        clearInterval(timer);
                    }
                } catch(e) {}
                
                if (attempts > 20) {
                    clearInterval(timer);
                }
            }, 250);
        })();
        """
    }
    
    // MARK: - WebContent process crash recovery
    
    // Called by WebKit when the WebContent process dies (e.g. kill -9 / OOM).
    // Recreates the WebView content, reuses the existing session/restoration
    // mechanisms (WKWebsiteDataStore.default() cookies + UserDefaults) and
    // re-applies the last known track/position so playback can continue.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Log.web.error("WebContent process terminated - starting crash recovery")
        
        guard !isRecoveringFromTermination else {
            Log.web.debug("Recovery already in flight; ignoring duplicate termination callback")
            return
        }
        isRecoveringFromTermination = true
        
        // Snapshot the last known playback state using existing restoration defaults.
        recoveryVideoId = UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? ""
        recoveryTime = UserDefaults.standard.double(forKey: "YTM_lastTime")
        recoveryResumePlayback = NowPlayingManager.shared.currentState.isPlaying
        if NowPlayingManager.shared.isWithinWakeSuppressionWindow() {
            recoveryResumePlayback = false
        }
        Log.web.debug("Recovery snapshot: video=\(self.recoveryVideoId) time=\(self.recoveryTime)s wasPlaying=\(self.recoveryResumePlayback)")
        
        // Drop stale callbacks from the dying process and re-wire the message
        // bridge so only the freshly restored WebContent can drive player state.
        NowPlayingManager.shared.handleWebContentTermination()
        
        // Restore the WebView: prefer the last saved watch page (authenticated
        // session survives because cookies live in WKWebsiteDataStore.default()),
        // falling back to the currently committed page, then the YTM root.
        var targetUrlStr = UserDefaults.standard.string(forKey: "YTM_lastUrl") ?? ""

        if !recoveryVideoId.isEmpty {
            targetUrlStr =
                "https://music.youtube.com/watch?v=\(recoveryVideoId)&t=\(max(0, Int(recoveryTime)))"
        } else if !targetUrlStr.contains("music.youtube.com") {
            targetUrlStr =
                webView.url?.absoluteString ??
                "https://music.youtube.com/"
        }
        hideOfflineOverlay()
        
        if let url = URL(string: targetUrlStr) {
            Log.web.debug("WebView restoration: reloading \(url.absoluteString)")
            webView.load(URLRequest(url: url))
        } else {
            Log.web.debug("WebView restoration: reloading current page")
            webView.reload()
        }
        
        startRecoveryWatchdog()
    }
    
    // If the restored page never finishes loading (e.g. offline), release the
    // recovery state so the app resumes normal handling of player updates.
    private func startRecoveryWatchdog() {
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.isRecoveringFromTermination else { return }
            Log.web.error("WebContent recovery did not complete within watchdog window")
            self.isRecoveringFromTermination = false
            self.recoveryWatchdog = nil
            NowPlayingManager.shared.markTerminationRecoveryComplete()
        }
        recoveryWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 45.0, execute: watchdog)
    }
    
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        progressView.isHidden = true
        handleNavigationFailure(error)
    }
    
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        progressView.isHidden = true
        handleNavigationFailure(error)
    }
    
    private func handleNavigationFailure(_ error: Error) {
        let nsError = error as NSError
        Log.web.error("Navigation failed: \(error.localizedDescription) (code: \(nsError.code))")
        
        if isRecoveringFromTermination {
            Log.web.error("WebContent recovery failed during navigation: \(error.localizedDescription)")
        }
        
        if nsError.code == NSURLErrorCancelled { return }
        
        if !NetworkMonitor.shared.isReachable ||
           (nsError.domain == NSURLErrorDomain && [
            NSURLErrorNotConnectedToInternet,
            NSURLErrorCannotFindHost,
            NSURLErrorCannotConnectToHost,
            NSURLErrorTimedOut,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorDNSLookupFailed,
            NSURLErrorDataNotAllowed
           ].contains(nsError.code)) {
            showOfflineOverlay()
        }
    }
    
    private func showOfflineOverlay() {
        offlineOverlay.updateNetworkState(isReachable: NetworkMonitor.shared.isReachable)
        offlineOverlay.isHidden = false
    }
    
    private func hideOfflineOverlay() {
        offlineOverlay.isHidden = true
    }
    
    // MARK: - Player-page parking
    // Keeps the WebView parked on a lean watch page while in player mode so the
    // heavy home/search browse DOM isn't held in the WebContent process.
    public func parkOnPlayerPage() {
        if let currentURL = webView.url?.absoluteString, currentURL.contains("watch?v=") {
            return
        }
        var watchUrlStr = UserDefaults.standard.string(forKey: "YTM_lastUrl") ?? ""
        if watchUrlStr.isEmpty, let videoId = UserDefaults.standard.string(forKey: "YTM_lastVideoId"), !videoId.isEmpty {
            watchUrlStr = "https://music.youtube.com/watch?v=\(videoId)"
        }
        if !watchUrlStr.isEmpty, watchUrlStr.contains("watch?v="),
           let url = URL(string: watchUrlStr) {
            if webView.url == url { return }
            Log.web.debug("Parking player on watch page: \(url.absoluteString)")
            webView.load(URLRequest(url: url))
            return
        }
        if let currentURL = webView.url?.absoluteString, !currentURL.contains("music.youtube.com") {
            loadMusicHome()
        }
    }

    // MARK: - Instant Router Navigation (app.resolveCommand) with Watchdog & Generation Counter
    private var navigationGeneration: UInt64 = 0
    private var routerWatchdogItem: DispatchWorkItem?

    public func navigateToVideo(videoId: String) {
        guard !videoId.isEmpty else { return }
        navigationGeneration &+= 1
        let currentGeneration = navigationGeneration
        
        routerWatchdogItem?.cancel()
        routerWatchdogItem = nil

        let escapedVideoId = videoId.replacingOccurrences(of: "'", with: "\\'")
        let routerJS = """
        (function() {
            var videoId = '\(escapedVideoId)';
            window.__mooziacNavigationGeneration = \(currentGeneration);
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }

            // 1. Check if already on this exact video
            try {
                var m = window.location.href.match(/[?&]v=([^&]+)/);
                if (m && m[1] === videoId) {
                    var v = document.querySelector('video');
                    if (v && v.paused) v.play().catch(function(){});
                    return { success: true, method: 'alreadyPlaying' };
                }
            } catch(e) {}

            // 2. Check if track is present in active Up Next queue and click it (instant 0ms transition)
            try {
                var queueItems = document.querySelectorAll('ytmusic-player-queue-item');
                for (var i = 0; i < queueItems.length; i++) {
                    var item = queueItems[i];
                    if (item.data && (item.data.videoId === videoId || (item.data.navigationEndpoint && item.data.navigationEndpoint.watchEndpoint && item.data.navigationEndpoint.watchEndpoint.videoId === videoId))) {
                        item.click();
                        return { success: true, method: 'queueClick' };
                    }
                }
            } catch(e) {}

            // 3. In-place SPA Router navigation via ytmusic-app.resolveCommand (avoids full page reload)
            try {
                var app = document.querySelector('ytmusic-app');
                if (app && typeof app.resolveCommand === 'function') {
                    app.resolveCommand({
                        watchEndpoint: {
                            videoId: videoId
                        }
                    });
                    return { success: true, method: 'resolveCommand' };
                }
            } catch(e) {}

            // 4. Fallback: Navigate page directly via window.location.replace
            var targetUrl = 'https://music.youtube.com/watch?v=' + videoId;
            window.location.replace(targetUrl);
            return { success: true, method: 'locationReplace' };
        })();
        """

        webView.evaluateJavaScript(routerJS) { [weak self] result, error in
            guard let self = self else { return }
            guard self.navigationGeneration == currentGeneration else { return }

            if error != nil {
                let targetUrlStr = "https://music.youtube.com/watch?v=\(escapedVideoId)"
                if let url = URL(string: targetUrlStr) {
                    self.webView.load(URLRequest(url: url))
                }
                return
            }

            if let dict = result as? [String: Any], (dict["method"] as? String) == "resolveCommand" {
                let watchdog = DispatchWorkItem { [weak self] in
                    guard let self = self, self.navigationGeneration == currentGeneration else { return }
                    if NowPlayingManager.shared.currentVideoId != videoId {
                        let targetUrlStr = "https://music.youtube.com/watch?v=\(escapedVideoId)"
                        if let url = URL(string: targetUrlStr) {
                            self.webView.load(URLRequest(url: url))
                        }
                    }
                }
                self.routerWatchdogItem = watchdog
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: watchdog)
            }
        }
    }

    // MARK: - Infinite Flow (Never-Ending Autoplay)
    public func triggerInfiniteFlow(seededFrom videoId: String = "") {
        navigationGeneration &+= 1
        let currentGeneration = navigationGeneration

        routerWatchdogItem?.cancel()
        routerWatchdogItem = nil

        let escapedVideoId = videoId.replacingOccurrences(of: "'", with: "\\'")
        let infiniteFlowJS = """
        (function() {
            var seedVid = '\(escapedVideoId)';
            var gen = \(currentGeneration);
            window.__mooziacNavigationGeneration = gen;
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }

            // Priority 1: If player bar Next button is active and has queued items, click it for 0ms transition
            try {
                var nextBtn = document.querySelector('ytmusic-player-bar .next-button') ||
                              document.querySelector('.next-button') ||
                              document.querySelector('tp-yt-paper-icon-button.next-button');
                if (nextBtn && !nextBtn.hasAttribute('disabled') && nextBtn.getAttribute('aria-disabled') !== 'true') {
                    nextBtn.click();
                    return { success: true, method: 'nextButton' };
                }
            } catch(e) {}

            // Priority 2: HTML5 player nextVideo()
            try {
                var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.nextVideo === 'function') {
                    p.nextVideo();
                    return { success: true, method: 'playerNext' };
                }
            } catch(e) {}

            // Fallback seed extraction from player data or current URL if not provided
            if (!seedVid) {
                try {
                    var pl = document.querySelector('#movie_player') || document.querySelector('ytmusic-player')?.playerApi;
                    if (pl && typeof pl.getVideoData === 'function') {
                        var vd = pl.getVideoData();
                        if (vd && vd.video_id) seedVid = vd.video_id;
                    }
                } catch(e) {}
                if (!seedVid) {
                    try {
                        var m = window.location.href.match(/[?&]v=([^&]+)/);
                        if (m && m[1]) seedVid = m[1];
                    } catch(e) {}
                }
            }

            // Priority 3: Dispatch native radio resolveCommand seeded from the last track
            try {
                var app = document.querySelector('ytmusic-app');
                if (app && typeof app.resolveCommand === 'function' && seedVid) {
                    app.resolveCommand({
                        watchEndpoint: {
                            videoId: seedVid,
                            playlistId: 'RDAMVM' + seedVid,
                            params: 'wAEB'
                        }
                    });
                    setTimeout(function() {
                        try {
                            var pl = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                            if (pl && typeof pl.nextVideo === 'function') {
                                pl.nextVideo();
                            }
                            if (pl && typeof pl.playVideo === 'function') {
                                pl.playVideo();
                            }
                        } catch(err) {}
                    }, 250);
                    return { success: true, method: 'resolveRadio' };
                }
            } catch(e) {}

            // Priority 4: Direct URL replacement with radio list
            if (seedVid) {
                window.location.replace('https://music.youtube.com/watch?v=' + encodeURIComponent(seedVid) + '&list=RDAMVM' + encodeURIComponent(seedVid));
                return { success: true, method: 'urlRadio' };
            }

            return { success: false, method: 'none' };
        })();
        """

        webView.evaluateJavaScript(infiniteFlowJS) { [weak self] result, error in
            guard let self = self else { return }
            guard self.navigationGeneration == currentGeneration else { return }
            let dict = result as? [String: Any]
            let method = dict?["method"] as? String ?? "unknown"
            Log.web.debug("Infinite Flow dispatched with method: \(method)")

            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.selectSongTab()
            }
        }
    }

    public func loadGoogleLogin() {
        NowPlayingManager.shared.flushSessionState(keepCookies: true)
        let urlString = "https://accounts.google.com/AccountChooser?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F"
        guard let url = URL(string: urlString) else { return }
        webView.customUserAgent = YTMWebViewContainer.userAgent
        var request = URLRequest(url: url)
        request.setValue(YTMWebViewContainer.userAgent, forHTTPHeaderField: "User-Agent")
        webView.load(request)
    }

    public static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    // MARK: - WKUIDelegate & Navigation Policy for Single-Window Google Auth
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
            decisionHandler(.cancel)
            return
        }
        
        if let url = navigationAction.request.url {
            let urlString = url.absoluteString
            if urlString.contains("accounts.google.com/ManageAccount") {
                decisionHandler(.cancel)
                loadMusicHome()
                return
            }
        }
        
        decisionHandler(.allow)
    }
}
