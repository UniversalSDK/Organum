import AppKit
import WebKit

final class PassthroughBrowserContainerView: NSView {
    var isHitTestingEnabled: Bool = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isHitTestingEnabled else { return nil }
        return super.hitTest(point)
    }
}

class MainViewController: NSViewController, DynamicIslandPlayerViewDelegate, HeaderViewDelegate, OfflineLibraryViewDelegate, PlaylistLibraryViewDelegate {
    let headerView = HeaderView()
    let webViewContainer = YTMWebViewContainer()
    let dynamicIslandPlayer = DynamicIslandPlayerView()
    let offlineLibraryView = OfflineLibraryView()
    let playlistLibraryView = PlaylistLibraryView()
    private let browserContainerView = PassthroughBrowserContainerView()
    private let browserGlassBackdrop = NSVisualEffectView()
    private var webViewPlacementConstraints: [NSLayoutConstraint] = []
    
    var onChangeSize: ((CGFloat, CGFloat) -> Void)?
    var onChangeSizeAnimated: ((CGFloat, CGFloat, Bool) -> Void)?
    var onResetPosition: (() -> Void)?
    public var isBrowserMode: Bool = false
    public var isOfflineLibraryMode: Bool = false
    public var isPlaylistLibraryMode: Bool = false
    
    private static let preferFullBrowserKey = "YTM_preferFullBrowser"
    private static let browserWidthKey = "YTM_browserWidth"
    private static let browserHeightKey = "YTM_browserHeight"
    private static let defaultBrowserSize = NSSize(width: 960, height: 690)
    static let compactPlayerHeight: CGFloat = 128

    private var prefersFullBrowser: Bool {
        get { UserDefaults.standard.object(forKey: Self.preferFullBrowserKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: Self.preferFullBrowserKey) }
    }

    public var savedBrowserSize: NSSize {
        let w = CGFloat(UserDefaults.standard.double(forKey: Self.browserWidthKey))
        let h = CGFloat(UserDefaults.standard.double(forKey: Self.browserHeightKey))
        guard w >= 620, h >= 440 else { return Self.defaultBrowserSize }
        return NSSize(width: w, height: h)
    }

    public func saveBrowserSize(_ size: NSSize) {
        guard size.width >= 620, size.height >= 440 else { return }
        UserDefaults.standard.set(Double(size.width), forKey: Self.browserWidthKey)
        UserDefaults.standard.set(Double(size.height), forKey: Self.browserHeightKey)
    }

    public func currentPreferredPanelSize() -> NSSize {
        if isBrowserMode {
            return savedBrowserSize
        }
        if isOfflineLibraryMode || isPlaylistLibraryMode {
            return NSSize(width: 380, height: 420)
        }
        if dynamicIslandPlayer.isHeroArtworkExpanded {
            return NSSize(
                width: 360,
                height: dynamicIslandPlayer.isHeroControlsHidden ? heroIdleWindowHeight : heroControlsWindowHeight
            )
        }
        if dynamicIslandPlayer.isSettingsExpanded {
            switch dynamicIslandPlayer.activeSettingsMode {
            case .visual: return NSSize(width: 360, height: 330)
            case .preferences: return NSSize(width: 360, height: 458)
            case .playlist: return NSSize(width: 360, height: 450)
            case .search: return NSSize(width: 360, height: 420)
            }
        }
        return NSSize(width: 360, height: Self.compactPlayerHeight)
    }

    public func updateTrayAnchorOffset(trayMidXInScreen: CGFloat, panelMinX: CGFloat, panelWidth: CGFloat) {
        headerView.updateTrayAnchorX(trayMidXInScreen - panelMinX, panelWidth: panelWidth)
    }

    override func loadView() {
        let browserSize = savedBrowserSize
        let width: CGFloat = prefersFullBrowser ? browserSize.width : 360
        let height: CGFloat = prefersFullBrowser ? browserSize.height : Self.compactPlayerHeight
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupObservers()
        setBrowserVisible(prefersFullBrowser)
        setOfflineLibraryVisible(false)
        setPlaylistLibraryVisible(false)
        
        // Start Global Shortcuts Monitor
        GlobalHotKeyManager.shared.startMonitoring()
    }
    
    private func setupUI() {
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        
        dynamicIslandPlayer.translatesAutoresizingMaskIntoConstraints = false
        dynamicIslandPlayer.delegate = self

        offlineLibraryView.translatesAutoresizingMaskIntoConstraints = false
        offlineLibraryView.delegate = self
        offlineLibraryView.isHidden = true

        playlistLibraryView.translatesAutoresizingMaskIntoConstraints = false
        playlistLibraryView.delegate = self
        playlistLibraryView.isHidden = true
        
        browserContainerView.translatesAutoresizingMaskIntoConstraints = false
        browserContainerView.wantsLayer = true
        browserContainerView.layer?.backgroundColor = NSColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 0.50).cgColor
        browserContainerView.layer?.cornerRadius = 18.0
        browserContainerView.layer?.cornerCurve = .continuous
        browserContainerView.layer?.masksToBounds = true
        browserContainerView.layer?.borderWidth = 0.0
        browserContainerView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.22).cgColor
        browserContainerView.alphaValue = 0.001
        browserContainerView.isHidden = false

        browserGlassBackdrop.translatesAutoresizingMaskIntoConstraints = false
        browserGlassBackdrop.material = .popover
        browserGlassBackdrop.blendingMode = .behindWindow
        browserGlassBackdrop.state = .active
        
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.delegate = self
        headerView.isHidden = true // Hide headerView in player mode to prevent hit-testing overlap with player buttons!
        
        webViewContainer.translatesAutoresizingMaskIntoConstraints = false
        
        browserContainerView.addSubview(browserGlassBackdrop)
        browserContainerView.addSubview(headerView)
        browserContainerView.addSubview(webViewContainer)
        
        view.addSubview(browserContainerView)
        view.addSubview(offlineLibraryView)
        view.addSubview(playlistLibraryView)
        view.addSubview(dynamicIslandPlayer)
        
        NSLayoutConstraint.activate([
            browserContainerView.topAnchor.constraint(equalTo: view.topAnchor),
            browserContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            browserContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            browserContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            browserGlassBackdrop.topAnchor.constraint(equalTo: browserContainerView.topAnchor),
            browserGlassBackdrop.bottomAnchor.constraint(equalTo: browserContainerView.bottomAnchor),
            browserGlassBackdrop.leadingAnchor.constraint(equalTo: browserContainerView.leadingAnchor),
            browserGlassBackdrop.trailingAnchor.constraint(equalTo: browserContainerView.trailingAnchor),
            
            headerView.topAnchor.constraint(equalTo: browserContainerView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: browserContainerView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: browserContainerView.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 32),
            
            offlineLibraryView.topAnchor.constraint(equalTo: view.topAnchor),
            offlineLibraryView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            offlineLibraryView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            offlineLibraryView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            playlistLibraryView.topAnchor.constraint(equalTo: view.topAnchor),
            playlistLibraryView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            playlistLibraryView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            playlistLibraryView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            dynamicIslandPlayer.topAnchor.constraint(equalTo: view.topAnchor),
            dynamicIslandPlayer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            dynamicIslandPlayer.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])

        webViewPlacementConstraints = browserWebViewConstraints()
        NSLayoutConstraint.activate(webViewPlacementConstraints)
    }

    private func browserWebViewConstraints() -> [NSLayoutConstraint] {
        [
            webViewContainer.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            webViewContainer.bottomAnchor.constraint(equalTo: browserContainerView.bottomAnchor),
            webViewContainer.leadingAnchor.constraint(equalTo: browserContainerView.leadingAnchor),
            webViewContainer.trailingAnchor.constraint(equalTo: browserContainerView.trailingAnchor),
        ]
    }

    private func moveWebViewContainer(to host: NSView, constraints: [NSLayoutConstraint]) {
        if webViewContainer.superview === host && !webViewPlacementConstraints.isEmpty {
            if webViewContainer.isHidden {
                webViewContainer.isHidden = false
                webViewContainer.alphaValue = 1
            }
            return
        }
        NSLayoutConstraint.deactivate(webViewPlacementConstraints)
        if webViewContainer.superview !== host {
            webViewContainer.removeFromSuperview()
            host.addSubview(webViewContainer)
        }
        webViewContainer.translatesAutoresizingMaskIntoConstraints = false
        webViewPlacementConstraints = constraints
        NSLayoutConstraint.activate(webViewPlacementConstraints)
        webViewContainer.isHidden = false
        webViewContainer.alphaValue = 1
        host.layoutSubtreeIfNeeded()
        webViewContainer.layoutSubtreeIfNeeded()
    }
    
    private func setupObservers() {
        NowPlayingManager.shared.addObserver { [weak self] state in
            self?.dynamicIslandPlayer.updateState(state)
        }
    }
    
    private func applyPanelSize(width: CGFloat, height: CGFloat, animated: Bool) {
        let canAnimate = animated && (view.window?.isVisible == true)
        if canAnimate, let animCallback = onChangeSizeAnimated {
            animCallback(width, height, true)
        } else {
            onChangeSize?(width, height)
        }
    }

    func setBrowserVisible(_ visible: Bool) {
        isBrowserMode = visible
        browserContainerView.isHitTestingEnabled = visible
        dynamicIslandPlayer.collapseSettings()
        if visible {
            // If the expanded artwork/video view is still open, close it first. That hands the
            // webview back to the browser container and turns off the "video only" page styling.
            // Otherwise the browser opens showing the stripped-down video-only page.
            if dynamicIslandPlayer.isHeroArtworkExpanded {
                dynamicIslandPlayer.collapseHeroStage()
            }
            if isOfflineLibraryMode {
                setOfflineLibraryVisible(false)
            }
            if isPlaylistLibraryMode {
                setPlaylistLibraryVisible(false)
            }
            browserGlassBackdrop.isHidden = false
            browserGlassBackdrop.state = .active
            headerView.isHidden = false
            browserContainerView.isHidden = false
            browserContainerView.layer?.borderWidth = 1.0
            dynamicIslandPlayer.isHidden = true
            offlineLibraryView.isHidden = true
            playlistLibraryView.isHidden = true
            let targetSize = savedBrowserSize
            applyPanelSize(width: targetSize.width, height: targetSize.height, animated: true)
            if view.window?.isVisible == true {
                browserContainerView.alphaValue = 0.0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    browserContainerView.animator().alphaValue = 1.0
                }
            } else {
                browserContainerView.alphaValue = 1.0
            }
            webViewContainer.selectSongTab()
            // Show YouTube Music's real page (video, backgrounds, clickable song tiles) instead
            // of the mini-player's stripped-down compact styling.
            webViewContainer.setCompactModeEnabled(false)
        } else {
            headerView.isHidden = true // Hide headerView in player mode!
            browserGlassBackdrop.state = .inactive
            browserGlassBackdrop.isHidden = true
            browserContainerView.alphaValue = 0.001
            browserContainerView.isHidden = false
            browserContainerView.layer?.borderWidth = 0.0
            if !isOfflineLibraryMode && !isPlaylistLibraryMode {
                dynamicIslandPlayer.isHidden = false
                applyPanelSize(width: 360, height: Self.compactPlayerHeight, animated: true)
            }
            if let currentUrl = webViewContainer.webView.url?.absoluteString, !currentUrl.contains("music.youtube.com") {
                webViewContainer.loadMusicHome()
            }
            // Back to the compact mini-player: re-strip video/backgrounds so only album art shows.
            webViewContainer.setCompactModeEnabled(true)
        }
    }

    func setOfflineLibraryVisible(_ visible: Bool) {
        isOfflineLibraryMode = visible
        dynamicIslandPlayer.collapseSettings()
        if visible {
            if isBrowserMode {
                setBrowserVisible(false)
            }
            if isPlaylistLibraryMode {
                setPlaylistLibraryVisible(false)
            }
            dynamicIslandPlayer.isHidden = true
            browserContainerView.isHidden = true
            offlineLibraryView.isHidden = false
            offlineLibraryView.alphaValue = 1.0
            playlistLibraryView.isHidden = true
            offlineLibraryView.refreshLibrary()
            onChangeSize?(380, 420)
        } else {
            offlineLibraryView.isHidden = true
            if !isBrowserMode && !isPlaylistLibraryMode {
                dynamicIslandPlayer.isHidden = false
                browserContainerView.isHidden = false
                onChangeSize?(360, Self.compactPlayerHeight)
            }
        }
    }

    func setPlaylistLibraryVisible(_ visible: Bool) {
        isPlaylistLibraryMode = visible
        dynamicIslandPlayer.collapseSettings()
        if visible {
            if isBrowserMode {
                setBrowserVisible(false)
            }
            if isOfflineLibraryMode {
                setOfflineLibraryVisible(false)
            }
            dynamicIslandPlayer.isHidden = true
            browserContainerView.isHidden = true
            offlineLibraryView.isHidden = true
            playlistLibraryView.isHidden = false
            playlistLibraryView.alphaValue = 1.0
            playlistLibraryView.refresh()
            onChangeSize?(380, 420)
        } else {
            playlistLibraryView.isHidden = true
            if !isBrowserMode && !isOfflineLibraryMode {
                dynamicIslandPlayer.isHidden = false
                browserContainerView.isHidden = false
                onChangeSize?(360, Self.compactPlayerHeight)
            }
        }
    }
    
    // MARK: - DynamicIslandPlayerViewDelegate
    func dynamicIslandDidSearch(query: String) {
        playSearchQuery(query)
    }

    private func formatMenuBarTitle(title: String, artist: String = "", maxTotalLength: Int = 26) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)

        let combined: String
        if cleanArtist.isEmpty || cleanArtist == "Unknown Artist" {
            combined = cleanTitle
        } else if cleanTitle.count > 18 {
            combined = cleanTitle
        } else {
            combined = "\(cleanTitle) - \(cleanArtist)"
        }

        if combined.count > maxTotalLength {
            let truncateIndex = max(1, maxTotalLength - 3)
            return String(combined.prefix(truncateIndex)).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
        }
        return combined
    }

    private func formatMenuBarQuery(_ query: String, maxLength: Int = 22) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > maxLength {
            let truncateIndex = max(1, maxLength - 3)
            return String(trimmed.prefix(truncateIndex)).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
        }
        return trimmed
    }

    func dynamicIslandDidSelectTrack(videoId: String, title: String, artist: String) {
        PlaylistManager.shared.clearActiveContext()
        NowPlayingManager.shared.switchToOnlineMode()
        let shownTitle = formatMenuBarTitle(title: title, artist: artist, maxTotalLength: 24)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "▶ Playing: \"\(shownTitle)\"")
        PlaylistManager.shared.playOnlineVideo(videoId: videoId)
    }

    public func playSearchQuery(_ query: String) {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else { return }

        let isVideo = cleanQuery.hasPrefix("/")
        let targetQuery: String = {
            if cleanQuery.hasPrefix("/video ") {
                return String(cleanQuery.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if cleanQuery.hasPrefix("/v ") {
                return String(cleanQuery.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if cleanQuery.hasPrefix("/ ") {
                return String(cleanQuery.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if cleanQuery.hasPrefix("/") {
                return String(cleanQuery.dropFirst(1)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return cleanQuery
        }()
        guard !targetQuery.isEmpty else { return }

        // Mood change / search: explicitly release any active playlist context
        PlaylistManager.shared.clearActiveContext()

        // 1. Offline Mode Search & Local Fallback
        if NowPlayingManager.shared.engineMode == .offline || !NetworkMonitor.shared.isReachable {
            if let result = findBestLocalTrack(for: targetQuery) {
                NowPlayingManager.shared.playOfflineTrack(result.best, in: result.matches)
                let shownOffline = formatMenuBarTitle(title: result.best.title, maxTotalLength: 24)
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "▶ Playing: \"\(shownOffline)\"")
                setBrowserVisible(false)
                setOfflineLibraryVisible(false)
                return
            } else if !NetworkMonitor.shared.isReachable {
                let shownQuery = formatMenuBarQuery(targetQuery, maxLength: 18)
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⚠️ Offline: No match for \"\(shownQuery)\"")
                return
            }
        }

        // 2. Online Mode Search
        NowPlayingManager.shared.switchToOnlineMode()
        setBrowserVisible(false)
        setOfflineLibraryVisible(false)

        Log.playback.debug("Searching and auto-playing '\(targetQuery)' (video: \(isVideo))")
        let shownQuery = formatMenuBarQuery(targetQuery, maxLength: 20)
        let prompt = isVideo ? "🎬 Video: \"\(shownQuery)\"" : "🔍 Searching: \"\(shownQuery)\""
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: prompt)

        // Fast Path: Resolve exact top matching song via InnerTube API without webView reload
        YTMClient.shared.searchTopTrack(query: targetQuery, filter: isVideo ? .videos : .songs) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success(let track):
                    Log.playback.info("Direct search resolved track '\(track.title)' by '\(track.artist)' (videoId: \(track.videoId))")
                    let displayTitle = self.formatMenuBarTitle(title: track.title, artist: track.artist, maxTotalLength: 24)
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "▶ Playing: \"\(displayTitle)\"")
                    self.webViewContainer.navigateToVideo(videoId: track.videoId)
                case .failure(let error):
                    Log.playback.warning("InnerTube search fallback to webView search page: \(error.localizedDescription)")
                    self.performWebViewSearchFallback(query: targetQuery)
                }
            }
        }
    }

    private func performWebViewSearchFallback(query: String) {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://music.youtube.com/search?q=\(encoded)") else { return }

        webViewContainer.webView.load(URLRequest(url: url))
        let shownQuery = formatMenuBarQuery(query, maxLength: 20)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "🔍 Playing: \"\(shownQuery)\"")

        // Evaluate safe autoplay script after page has had time to load
        for delay in [1.2, 2.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.webViewContainer.webView.evaluateJavaScript(Self.safeSearchAutoPlayJS, completionHandler: nil)
            }
        }
    }

    public static let safeSearchAutoPlayJS = """
    (function() {
        var href = window.location.href;
        if (href.indexOf('music.youtube.com') === -1 || href.indexOf('search?q=') === -1) {
            return;
        }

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

        function ensurePlaying() {
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.playVideo === 'function') {
                    var state = typeof player.getPlayerState === 'function' ? player.getPlayerState() : -1;
                    if (state !== 1 && state !== 3) {
                        player.playVideo();
                    }
                }
            } catch(e) {}

            try {
                var video = document.querySelector('video');
                if (video && video.paused && !video.ended && video.readyState >= 1) {
                    video.play().catch(function(){});
                }
            } catch(e) {}

            try {
                var playBtn = document.querySelector('ytmusic-player-bar #play-pause-button[aria-label="Play"]') ||
                              document.querySelector('#play-pause-button[title="Play"]');
                if (playBtn) {
                    triggerClick(playBtn);
                }
            } catch(e) {}
        }

        var clickedTrack = false;

        function findAndPlayTopTrack() {
            if (window.location.href.indexOf('search?q=') === -1) return false;

            var searchContainer = document.querySelector('ytmusic-tab-renderer[page-type="MUSIC_PAGE_TYPE_SEARCH"]') ||
                                  document.querySelector('ytmusic-section-list-renderer') ||
                                  document.querySelector('ytmusic-search-page');
            if (!searchContainer) return false;

            if (!clickedTrack) {
                // Priority 1: Top Result Card ONLY if it is a Song or Video (not artist radio/shuffle)
                var topCard = searchContainer.querySelector('ytmusic-card-shelf-renderer');
                if (topCard) {
                    var subEl = topCard.querySelector('.subtitle') || topCard.querySelector('#subtitle');
                    var subText = subEl ? (subEl.textContent || '') : '';
                    var isArtist = subText.toLowerCase().indexOf('artist') !== -1;
                    var isPodcast = subText.toLowerCase().indexOf('episode') !== -1 || subText.toLowerCase().indexOf('podcast') !== -1;

                    if (!isArtist && !isPodcast) {
                        var topCardBtn = topCard.querySelector('ytmusic-play-button-renderer #button') ||
                                         topCard.querySelector('ytmusic-play-button-renderer') ||
                                         topCard.querySelector('#play-button');
                        if (topCardBtn && triggerClick(topCardBtn)) {
                            clickedTrack = true;
                            setTimeout(ensurePlaying, 350);
                            return true;
                        }
                    }

                    // For artist cards, check if the card contains individual top songs
                    var cardSong = topCard.querySelector('ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer #button') ||
                                   topCard.querySelector('ytmusic-responsive-list-item-renderer a.yt-simple-endpoint');
                    if (cardSong && triggerClick(cardSong)) {
                        clickedTrack = true;
                        setTimeout(ensurePlaying, 350);
                        return true;
                    }
                }

                // Priority 2: First Song in Songs shelf
                var songRows = searchContainer.querySelectorAll('ytmusic-responsive-list-item-renderer');
                for (var i = 0; i < songRows.length; i++) {
                    var row = songRows[i];
                    var btn = row.querySelector('ytmusic-play-button-renderer #button') ||
                              row.querySelector('ytmusic-play-button-renderer') ||
                              row.querySelector('.play-button') ||
                              row.querySelector('#play-button');
                    if (btn && triggerClick(btn)) {
                        clickedTrack = true;
                        setTimeout(ensurePlaying, 350);
                        return true;
                    }
                    var link = row.querySelector('a.yt-simple-endpoint') || row.querySelector('.title a');
                    if (link && triggerClick(link)) {
                        clickedTrack = true;
                        setTimeout(ensurePlaying, 350);
                        return true;
                    }
                }
            } else {
                ensurePlaying();
            }

            return false;
        }

        var attempts = 0;
        var timer = setInterval(function() {
            attempts++;
            if (findAndPlayTopTrack() || attempts > 25) {
                clearInterval(timer);
            }
        }, 250);
    })();
    """

    private func findBestLocalTrack(for query: String) -> (best: LocalTrack, matches: [LocalTrack])? {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return nil }

        let tracks = LocalLibraryManager.shared.allTracks
        guard !tracks.isEmpty else { return nil }

        var scored: [(track: LocalTrack, score: Int)] = []
        let queryWords = cleanQuery.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }

        for track in tracks {
            let tTitle = track.title.lowercased()
            let tArtist = track.artist.lowercased()
            let tAlbum = track.album.lowercased()

            var score = 0
            if tTitle == cleanQuery {
                score += 1000
            } else if tTitle.hasPrefix(cleanQuery) {
                score += 500
            } else if tTitle.contains(cleanQuery) {
                score += 300
            }

            if "\(tArtist) \(tTitle)".contains(cleanQuery) || "\(tTitle) \(tArtist)".contains(cleanQuery) {
                score += 400
            }

            for word in queryWords {
                if tTitle.contains(word) { score += 50 }
                if tArtist.contains(word) { score += 30 }
                if tAlbum.contains(word) { score += 10 }
            }

            if score > 0 {
                scored.append((track, score))
            }
        }

        scored.sort { $0.score > $1.score }
        if let top = scored.first {
            return (best: top.track, matches: scored.map { $0.track })
        }
        return nil
    }
    
    func dynamicIslandDidTapPlayPause() {
        NowPlayingManager.shared.togglePlayPause()
    }
    
    func dynamicIslandDidTapNext() {
        NowPlayingManager.shared.nextTrack()
    }
    
    func dynamicIslandDidTapPrevious() {
        NowPlayingManager.shared.previousTrack()
    }

    func dynamicIslandDidTapShuffle() {
        NowPlayingManager.shared.toggleShuffle()
    }

    func dynamicIslandDidTapRepeat() {
        NowPlayingManager.shared.toggleRepeat()
    }
    
    /// Window height for the expanded hero view when its controls have faded out (frame only).
    private var heroIdleWindowHeight: CGFloat { DynamicIslandPlayerView.heroVisualHeight }
    /// Window height for the expanded hero view while the controls are visible.
    private var heroControlsWindowHeight: CGFloat {
        DynamicIslandPlayerView.heroVisualHeight + DynamicIslandPlayerView.heroControlsExtraHeight
    }

    func dynamicIslandDidToggleExpanded(expanded: Bool) {
        if expanded {
            if dynamicIslandPlayer.isHeroArtworkExpanded {
                if dynamicIslandPlayer.isHeroControlsHidden {
                    applyPanelSize(width: 360, height: heroIdleWindowHeight, animated: true)
                } else {
                    applyPanelSize(width: 360, height: heroControlsWindowHeight, animated: true)
                }
            } else {
                switch dynamicIslandPlayer.activeSettingsMode {
                case .visual:
                    applyPanelSize(width: 360, height: 330, animated: true)
                case .preferences:
                    applyPanelSize(width: 360, height: 458, animated: true)
                case .playlist:
                    applyPanelSize(width: 360, height: 450, animated: true)
                case .search:
                    applyPanelSize(width: 360, height: 420, animated: true)
                }
            }
        } else {
            applyPanelSize(width: 360, height: Self.compactPlayerHeight, animated: true)
        }
    }

    func dynamicIslandDidToggleHeroIdle(isIdle: Bool) {
        if isIdle {
            if let onChangeSizeAnimated = onChangeSizeAnimated {
                onChangeSizeAnimated(360, heroIdleWindowHeight, true)
            } else {
                onChangeSize?(360, heroIdleWindowHeight)
            }
        } else {
            if let onChangeSizeAnimated = onChangeSizeAnimated {
                onChangeSizeAnimated(360, heroControlsWindowHeight, true)
            } else {
                onChangeSize?(360, heroControlsWindowHeight)
            }
        }
    }

    func dynamicIslandDidToggleVisualStage(isActive: Bool, hostView: NSView?) {
        if isActive, let host = hostView {
            moveWebViewContainer(
                to: host,
                constraints: [
                    webViewContainer.topAnchor.constraint(equalTo: host.topAnchor),
                    webViewContainer.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                    webViewContainer.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                    webViewContainer.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                ]
            )
            webViewContainer.setVisualDrawerModeEnabled(true)
        } else {
            moveWebViewContainer(to: browserContainerView, constraints: browserWebViewConstraints())
            webViewContainer.setVisualDrawerModeEnabled(false)
            webViewContainer.setCompactModeEnabled(true)
        }
    }
    
    func dynamicIslandDidSeek(to seconds: Double) {
        NowPlayingManager.shared.seek(to: seconds)
    }
    
    func dynamicIslandDidTapWebBrowser() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let next = !self.isBrowserMode
            self.prefersFullBrowser = next
            self.setBrowserVisible(next)
        }
    }

    func showFullBrowser() {
        let apply = { [weak self] in
            guard let self = self else { return }
            self.prefersFullBrowser = true
            if !self.isBrowserMode {
                self.setBrowserVisible(true)
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    func showMiniPlayerLibrary(tab: DynamicIslandPlayerView.LibraryTab) {
        let apply = { [weak self] in
            guard let self = self else { return }
            self.prefersFullBrowser = false
            if self.isBrowserMode {
                self.setBrowserVisible(false)
            }
            self.dynamicIslandPlayer.expandLibrary(tab: tab)
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    func dynamicIslandDidTapOfflineLibrary() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let willShow = !self.isPlaylistLibraryMode
            self.setPlaylistLibraryVisible(willShow)
            if willShow {
                self.playlistLibraryView.refresh()
            }
        }
    }
    
    func dynamicIslandDidTapResetPosition() {
        StatusItemManager.shared?.dockBackToMenuBar()
        onResetPosition?()
    }

    func dynamicIslandDidTapPlaylistLibrary(playlistID: String?) {
        setPlaylistLibraryVisible(true)
        if let id = playlistID {
            playlistLibraryView.openPlaylist(id: id)
        } else {
            playlistLibraryView.openPlaylists()
        }
    }

    // MARK: - OfflineLibraryViewDelegate
    func offlineLibraryDidSelectTrack(_ track: LocalTrack, in queue: [LocalTrack]) {
        NowPlayingManager.shared.playOfflineTrack(track, in: queue)
        setOfflineLibraryVisible(false)
    }

    func offlineLibraryDidRequestClose() {
        setOfflineLibraryVisible(false)
    }

    func offlineLibraryDidRequestImport() {
        // Handled directly inside OfflineLibraryView
    }
    
    // MARK: - PlaylistLibraryViewDelegate
    func playlistLibraryDidRequestClose() {
        setPlaylistLibraryVisible(false)
    }

    func playlistLibraryDidPlayOnline(videoId: String) {
        NowPlayingManager.shared.switchToOnlineMode()
        setPlaylistLibraryVisible(false)
        PlaylistManager.shared.playOnlineVideo(videoId: videoId)
    }
    
    // MARK: - HeaderViewDelegate
    func headerViewDidTapBack() {
        if webViewContainer.webView.canGoBack { webViewContainer.webView.goBack() }
    }
    
    func headerViewDidTapForward() {
        if webViewContainer.webView.canGoForward { webViewContainer.webView.goForward() }
    }
    
    func headerViewDidTapReload() {
        webViewContainer.reloadPlayerEngine()
    }
    
    func headerViewDidTapHome() {
        webViewContainer.loadMusicHome()
    }
    
    func headerViewDidTapAccount() {
        setBrowserVisible(true)
        webViewContainer.loadGoogleLogin()
    }
    
    func headerViewDidTapPlayerOnly() {
        prefersFullBrowser = false
        setBrowserVisible(false)
    }
    
    func spotifyPlayerDidTapLogin() {
        setBrowserVisible(true)
        webViewContainer.loadGoogleLogin()
    }
}
