import AppKit
import UniformTypeIdentifiers

final class MenuCapsuleToggleRowView: NSView {
    let titleLabel: NSTextField
    let toggle: NativeCapsuleToggleView
    var onToggle: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?
    
    private(set) var isHighlighted: Bool = false {
        didSet {
            guard isHighlighted != oldValue else { return }
            titleLabel.textColor = isHighlighted ? .selectedMenuItemTextColor : .labelColor
            needsDisplay = true
        }
    }
    
    init(title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        self.toggle = NativeCapsuleToggleView(frame: NSRect(x: 236, y: 4, width: 32, height: 18))
        self.toggle.isMenuContext = true
        self.titleLabel = NSTextField(labelWithString: title)
        
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
        
        autoresizingMask = [.width]
        
        titleLabel.font = NSFont.menuFont(ofSize: 0)
        titleLabel.textColor = .labelColor
        titleLabel.isBezeled = false
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.drawsBackground = false
        titleLabel.lineBreakMode = .byTruncatingTail
        
        toggle.isOn = isOn
        toggle.updateVisuals(animated: false)
        toggle.onToggle = { [weak self] state in
            self?.onToggle?(state)
        }
        
        addSubview(titleLabel)
        addSubview(toggle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layout() {
        super.layout()
        // Standard macOS menu text margin is 14pt (aligned with standard NSMenuItem)
        let leftMargin: CGFloat = 14.0
        let rightMargin: CGFloat = 14.0
        let toggleWidth: CGFloat = 32.0
        let toggleHeight: CGFloat = 18.0
        
        let toggleX = bounds.width - rightMargin - toggleWidth
        let toggleY = round((bounds.height - toggleHeight) / 2.0)
        toggle.frame = NSRect(x: max(leftMargin + 60, toggleX), y: toggleY, width: toggleWidth, height: toggleHeight)
        
        let labelHeight: CGFloat = 18.0
        let labelY = round((bounds.height - labelHeight) / 2.0)
        let labelWidth = max(0, toggle.frame.minX - leftMargin - 10.0)
        titleLabel.frame = NSRect(x: leftMargin, y: labelY, width: labelWidth, height: labelHeight)
    }
    
    override var intrinsicContentSize: NSSize {
        let textWidth = titleLabel.attributedStringValue.size().width
        let minWidth: CGFloat = 14.0 + textWidth + 16.0 + 32.0 + 14.0
        return NSSize(width: max(280, minWidth), height: 26)
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }
    
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHighlighted = true
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHighlighted = false
    }
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            isHighlighted = false
        }
    }
    
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isHighlighted {
            let highlightRect = NSRect(x: 5, y: 1, width: bounds.width - 10, height: bounds.height - 2)
            let path = NSBezierPath(roundedRect: highlightRect, xRadius: 4.5, yRadius: 4.5)
            NSColor.selectedContentBackgroundColor.setFill()
            path.fill()
        }
    }
    
    override func hitTest(_ point: NSPoint) -> NSView? {
        if bounds.contains(point) {
            return self
        }
        return nil
    }
    
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        toggle.isOn.toggle()
        toggle.updateVisuals(animated: true)
        onToggle?(toggle.isOn)
    }
}

extension StatusItemManager {
    private func makeCapsuleToggleMenuItem(title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) -> (menuItem: NSMenuItem, toggleView: NativeCapsuleToggleView) {
        let rowView = MenuCapsuleToggleRowView(title: title, isOn: isOn, onToggle: onToggle)
        let menuItem = NSMenuItem()
        menuItem.view = rowView
        return (menuItem, rowView.toggle)
    }

    // MARK: Scrobbling (Quick Controls)

    private func addScrobbleToggle(for provider: ScrobbleProvider, to menu: NSMenu) {
        let manager = ScrobbleManager.shared
        let connected = manager.isConnected(provider)

        let toggleRes = makeCapsuleToggleMenuItem(
            title: String(format: L("%@ Scrobble", "Скробблинг %@"), provider.displayName),
            isOn: connected && manager.isEnabled(provider),
            onToggle: { enabled in
                if enabled && !manager.isConnected(provider) {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                        text: String(format: L("Connect %@ first", "Сначала подключите %@"), provider.displayName)
                    )
                    ScrobbleConnectUI.connect(provider)
                    return
                }
                manager.setEnabled(enabled, for: provider)
                let overlayText = enabled
                    ? String(format: L("✓ %@ Scrobbling: On", "✓ Скробблинг %@: Вкл"), provider.displayName)
                    : String(format: L("%@ Scrobbling: Off", "Скробблинг %@: Выкл"), provider.displayName)
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: overlayText)
            }
        )
        menu.addItem(toggleRes.menuItem)
    }

    private func addScrobbleAccountItems(for provider: ScrobbleProvider, to menu: NSMenu) {
        let manager = ScrobbleManager.shared
        let connected = manager.isConnected(provider)

        if connected {
            let name = manager.username(for: provider).map { " (@\($0))" } ?? ""
            let connectedLabel = String(format: L("%@: Connected", "%@: Подключено"), provider.displayName) + name
            let status = NSMenuItem(title: connectedLabel, action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)

            let disconnect = NSMenuItem(
                title: String(format: L("Disconnect %@", "Отключить %@"), provider.displayName),
                action: #selector(disconnectScrobbleProviderFromMenu(_:)),
                keyEquivalent: ""
            )
            disconnect.target = self
            disconnect.representedObject = provider.rawValue
            menu.addItem(disconnect)
        } else {
            let connect = NSMenuItem(
                title: String(format: L("Connect %@…", "Подключить %@…"), provider.displayName),
                action: #selector(connectScrobbleProviderFromMenu(_:)),
                keyEquivalent: ""
            )
            connect.target = self
            connect.representedObject = provider.rawValue
            menu.addItem(connect)
        }
    }

    @objc private func connectScrobbleProviderFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let provider = ScrobbleProvider(rawValue: raw) else { return }
        ScrobbleConnectUI.connect(provider)
    }

    @objc private func disconnectScrobbleProviderFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let provider = ScrobbleProvider(rawValue: raw) else { return }
        ScrobbleManager.shared.disconnect(provider)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
            text: String(format: L("%@ disconnected", "%@ отключён"), provider.displayName)
        )
    }
    
    private func makeGestureMappingMenuItem(for gesture: GestureType) -> NSMenuItem {
        let parentItem = NSMenuItem(title: gesture.displayName, action: nil, keyEquivalent: "")
        let subMenu = NSMenu(title: gesture.displayName)
        
        let currentAction = GestureMappingManager.shared.getAction(for: gesture)
        
        for action in GestureAction.allCases {
            let item = NSMenuItem(title: action.displayName, action: #selector(didSelectGestureMapping(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [
                "gestureRaw": gesture.rawValue,
                "actionRaw": action.rawValue
            ]
            item.state = (action == currentAction) ? .on : .off
            subMenu.addItem(item)
        }
        
        parentItem.submenu = subMenu
        return parentItem
    }
    
    @objc private func didSelectGestureMapping(_ sender: NSMenuItem) {
        guard let dict = sender.representedObject as? [String: String],
              let gRaw = dict["gestureRaw"], let aRaw = dict["actionRaw"],
              let gesture = GestureType(rawValue: gRaw),
              let action = GestureAction(rawValue: aRaw) else { return }
        
        GestureMappingManager.shared.setAction(action, for: gesture)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "\(gesture.displayName): \(action.displayName)")
    }

    func showContextMenu(_ sender: NSStatusBarButton) {
        let menu = NSMenu()
        
        let gestureMenu = NSMenu()
        
        var volumeSwipeToggle: NativeCapsuleToggleView?
        var rightCornerToggle: NativeCapsuleToggleView?
        var leftCornerToggle: NativeCapsuleToggleView?
        
        let masterGestureRes = makeCapsuleToggleMenuItem(
            title: L("Trackpad Gestures (Master)"),
            isOn: EdgeVolumeEngine.shared.isEnabled,
            onToggle: { enabled in
                EdgeVolumeEngine.shared.isEnabled = enabled
                volumeSwipeToggle?.isOn = enabled
                rightCornerToggle?.isOn = enabled
                leftCornerToggle?.isOn = enabled
            }
        )
        gestureMenu.addItem(masterGestureRes.menuItem)
        
        gestureMenu.addItem(NSMenuItem.separator())
        
        let volumeSwipeRes = makeCapsuleToggleMenuItem(
            title: L("Right Edge Volume Swipe"),
            isOn: EdgeVolumeEngine.shared.isRightEdgeVolumeEnabled,
            onToggle: { enabled in
                EdgeVolumeEngine.shared.isRightEdgeVolumeEnabled = enabled
            }
        )
        volumeSwipeToggle = volumeSwipeRes.toggleView
        gestureMenu.addItem(volumeSwipeRes.menuItem)
        
        let rightCornerRes = makeCapsuleToggleMenuItem(
            title: L("Bottom-Right Corner Taps"),
            isOn: EdgeVolumeEngine.shared.isRightCornerTapsEnabled,
            onToggle: { enabled in
                EdgeVolumeEngine.shared.isRightCornerTapsEnabled = enabled
            }
        )
        rightCornerToggle = rightCornerRes.toggleView
        gestureMenu.addItem(rightCornerRes.menuItem)
        
        let leftCornerRes = makeCapsuleToggleMenuItem(
            title: L("Bottom-Left Corner Taps"),
            isOn: EdgeVolumeEngine.shared.isLeftCornerTapsEnabled,
            onToggle: { enabled in
                EdgeVolumeEngine.shared.isLeftCornerTapsEnabled = enabled
            }
        )
        leftCornerToggle = leftCornerRes.toggleView
        gestureMenu.addItem(leftCornerRes.menuItem)
        
        gestureMenu.addItem(NSMenuItem.separator())
        
        let mappingParent = NSMenuItem(title: L("Custom Gesture Mappings"), action: nil, keyEquivalent: "")
        let mappingMenu = NSMenu(title: L("Custom Gesture Mappings"))
        
        for gesture in GestureType.allCases {
            mappingMenu.addItem(makeGestureMappingMenuItem(for: gesture))
        }
        
        mappingParent.submenu = mappingMenu
        gestureMenu.addItem(mappingParent)
        
        gestureMenu.addItem(NSMenuItem.separator())
        let showTutorialItem = NSMenuItem(title: L("Show Gesture Tutorial"), action: #selector(showGestureTutorialFromMenu), keyEquivalent: "t")
        showTutorialItem.target = self
        gestureMenu.addItem(showTutorialItem)
        
        let quickMenu = NSMenu(title: L("Quick Controls"))
        let playbackMenu = NSMenu(title: L("Playback & Options"))
        let accountMenu = NSMenu(title: L("Account & Sync"))
        let playerMenu = NSMenu(title: L("Player"))

        let openMusicItem = NSMenuItem(title: L("Open Organum (⌃⌥M)"), action: #selector(openMusicFromMenu), keyEquivalent: "m")
        openMusicItem.target = self
        menu.addItem(openMusicItem)

        let likedTrayItem = NSMenuItem(
            title: L("Favorites (Liked Songs)", "Избранное (понравившиеся)"),
            action: #selector(openLikedSongsFromTrayMenu),
            keyEquivalent: ""
        )
        likedTrayItem.target = self
        likedTrayItem.image = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil)
        menu.addItem(likedTrayItem)

        let historyTrayItem = NSMenuItem(
            title: L("Listening History", "История прослушивания"),
            action: #selector(openHistoryFromTrayMenu),
            keyEquivalent: ""
        )
        historyTrayItem.target = self
        historyTrayItem.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
        menu.addItem(historyTrayItem)

        let playlistsTrayItem = NSMenuItem(
            title: L("Playlists & Queue", "Плейлисты и очередь"),
            action: #selector(openPlaylistsFromTrayMenu),
            keyEquivalent: ""
        )
        playlistsTrayItem.target = self
        playlistsTrayItem.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: nil)
        menu.addItem(playlistsTrayItem)

        let pinRes = makeCapsuleToggleMenuItem(
            title: L("Pin Player on Top"),
            isOn: isPinnedOnTop,
            onToggle: { [weak self] enabled in
                self?.setPinnedOnTop(enabled)
            }
        )
        quickMenu.addItem(pinRes.menuItem)

        let pillRes = makeCapsuleToggleMenuItem(
            title: L("Menu Bar Track Pill", "Капсула трека в трее"),
            isOn: isMenuBarTrackPillEnabled,
            onToggle: { [weak self] enabled in
                self?.isMenuBarTrackPillEnabled = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled
                        ? L("✓ Menu Bar Track Pill: On", "✓ Капсула трека в трее: Вкл")
                        : L("Menu Bar Track Pill: Off", "Капсула трека в трее: Выкл")
                )
            }
        )
        quickMenu.addItem(pillRes.menuItem)

        let focusAudioRes = makeCapsuleToggleMenuItem(
            title: L("Focus Audio"),
            isOn: AppVolumeManager.shared.isAppVolumeOnly,
            onToggle: { enabled in
                AppVolumeManager.shared.isAppVolumeOnly = enabled
            }
        )
        quickMenu.addItem(focusAudioRes.menuItem)

        let shortcutsRes = makeCapsuleToggleMenuItem(
            title: L("Global Shortcuts"),
            isOn: GlobalHotKeyManager.shared.isEnabled,
            onToggle: { enabled in
                GlobalHotKeyManager.shared.isEnabled = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled
                        ? L("✓ Global Shortcuts: Enabled", "✓ Глобальные клавиши: Вкл")
                        : L("Global Shortcuts: Disabled", "Глобальные клавиши: Выкл")
                )
            }
        )
        quickMenu.addItem(shortcutsRes.menuItem)

        let blockMusicRes = makeCapsuleToggleMenuItem(
            title: L("Block Apple Music"),
            isOn: AppleMusicBlocker.shared.isEnabled,
            onToggle: { enabled in
                AppleMusicBlocker.shared.isEnabled = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled
                        ? L("✓ Block Apple Music: Enabled", "✓ Блокировка Apple Music: Вкл")
                        : L("Block Apple Music: Disabled", "Блокировка Apple Music: Выкл")
                )
            }
        )
        quickMenu.addItem(blockMusicRes.menuItem)

        if !GlobalHotKeyManager.shared.isAccessibilityGranted {
            let axItem = NSMenuItem(
                title: L("Enable Hardware Media Keys…", "Включить медиаклавиши…"),
                action: #selector(requestMediaKeyAccessibilityFromMenu),
                keyEquivalent: ""
            )
            axItem.target = self
            quickMenu.addItem(axItem)
        }

        let launchRes = makeCapsuleToggleMenuItem(
            title: L("Launch at Login"),
            isOn: LaunchAtLoginManager.isEnabled,
            onToggle: { enabled in
                if let error = LaunchAtLoginManager.setEnabled(enabled) {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                        text: L("Launch at Login failed: \(error)", "Ошибка автозапуска: \(error)")
                    )
                } else {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                        text: enabled
                            ? L("✓ Launch at Login: On", "✓ Автозапуск: Вкл")
                            : L("Launch at Login: Off", "Автозапуск: Выкл")
                    )
                }
            }
        )
        quickMenu.addItem(launchRes.menuItem)

        quickMenu.addItem(NSMenuItem.separator())
        let adBlockRes = makeCapsuleToggleMenuItem(
            title: L("Ad Blocker"),
            isOn: YouTubeSettings.shared.isAdBlockEnabled,
            onToggle: { enabled in
                YouTubeSettings.shared.isAdBlockEnabled = enabled
                if #available(macOS 15.4, *) {
                    Task { @MainActor in
                        await WebExtensionManager.shared.setAdBlockExtensionsEnabled(enabled)
                    }
                }
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled
                        ? L("✓ Ad Blocker: Enabled", "✓ Блокировка рекламы: Вкл")
                        : L("Ad Blocker: Disabled", "Блокировка рекламы: Выкл")
                )
            }
        )
        quickMenu.addItem(adBlockRes.menuItem)

        quickMenu.addItem(NSMenuItem.separator())
        addScrobbleToggle(for: .lastFM, to: quickMenu)
        addScrobbleToggle(for: .listenBrainz, to: quickMenu)
        quickMenu.addItem(NSMenuItem.separator())

        let autoPlayLaunch = NowPlayingManager.shared.isAutoPlayOnLaunchEnabled
        let autoPlayLaunchRes = makeCapsuleToggleMenuItem(
            title: L("Auto-Play on Launch"),
            isOn: autoPlayLaunch,
            onToggle: { enabled in
                NowPlayingManager.shared.isAutoPlayOnLaunchEnabled = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled
                        ? L("✓ Auto-Play on Launch: On", "✓ Автоплей при запуске: Вкл")
                        : L("Auto-Play on Launch: Off", "Автоплей при запуске: Выкл")
                )
            }
        )
        playbackMenu.addItem(autoPlayLaunchRes.menuItem)

        let wakeRes = makeCapsuleToggleMenuItem(
            title: L("Prevent Wake Auto-Play"),
            isOn: NowPlayingManager.shared.isPreventAutoplayOnWakeEnabled,
            onToggle: { enabled in
                NowPlayingManager.shared.isPreventAutoplayOnWakeEnabled = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled
                        ? L("✓ Prevent Wake Auto-Play: Enabled", "✓ Пауза после сна: Вкл")
                        : L("Prevent Wake Auto-Play: Disabled", "Пауза после сна: Выкл")
                )
            }
        )
        playbackMenu.addItem(wakeRes.menuItem)

        let discordBrandingRes = makeCapsuleToggleMenuItem(
            title: L("Hide Organum Branding"),
            isOn: DiscordRPCManager.shared.isBrandingHidden,
            onToggle: { enabled in
                DiscordRPCManager.shared.isBrandingHidden = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled
                        ? L("✓ Organum Branding: Hidden", "✓ Имя Organum в Discord: Скрыто")
                        : L("Organum Branding: Visible", "Имя Organum в Discord: Видно")
                )
            }
        )
        playbackMenu.addItem(discordBrandingRes.menuItem)

        let upNextRes = makeCapsuleToggleMenuItem(
            title: L("Up Next Alerts"),
            isOn: UpNextAlertManager.shared.isEnabled,
            onToggle: { enabled in UpNextAlertManager.shared.isEnabled = enabled }
        )
        playbackMenu.addItem(upNextRes.menuItem)
        playbackMenu.addItem(NSMenuItem.separator())
        let audioQualityParent = NSMenuItem(
            title: L("Audio Quality (YouTube Music)", "Качество звука (YouTube Music)"),
            action: nil,
            keyEquivalent: ""
        )
        audioQualityParent.submenu = makeMusicAudioQualitySubmenu()
        playbackMenu.addItem(audioQualityParent)
        let playbackParent = NSMenuItem(title: L("Playback & Options"), action: nil, keyEquivalent: "")
        playbackParent.submenu = playbackMenu
        quickMenu.addItem(playbackParent)
        let quickParent = NSMenuItem(title: L("Quick Controls"), action: nil, keyEquivalent: "")
        quickParent.submenu = quickMenu
        menu.addItem(quickParent)

        menu.addItem(NSMenuItem.separator())

        let gestureParent = NSMenuItem(title: L("Trackpad Gestures"), action: nil, keyEquivalent: "")
        gestureParent.submenu = gestureMenu
        menu.addItem(gestureParent)

        menu.addItem(NSMenuItem.separator())

        menu.addItem(NSMenuItem.separator())

        let settingsParent = NSMenuItem(title: L("Library & Downloads"), action: nil, keyEquivalent: "")
        let settingsMenu = NSMenu(title: L("Library & Downloads"))

        settingsMenu.addItem(NSMenuItem(title: L("Download Location"), action: nil, keyEquivalent: ""))
        let downloadLocationItem = NSMenuItem(title: currentDownloadLocationTitle(), action: nil, keyEquivalent: "")
        downloadLocationItem.isEnabled = false
        settingsMenu.addItem(downloadLocationItem)
        settingsMenu.addItem(NSMenuItem.separator())
        let selectLocationItem = NSMenuItem(title: L("Select Download Location…"), action: #selector(selectDownloadLocationFromMenu), keyEquivalent: "")
        selectLocationItem.target = self
        settingsMenu.addItem(selectLocationItem)
        let importAudioItem = NSMenuItem(title: L("Import Audio Files to Location…"), action: #selector(importAudioFilesFromMenu), keyEquivalent: "")
        importAudioItem.target = self
        settingsMenu.addItem(importAudioItem)
        let addFolderPlaylistItem = NSMenuItem(title: L("Add Local Songs Folder as Playlist…"), action: #selector(addLocalFolderPlaylistFromMenu), keyEquivalent: "")
        addFolderPlaylistItem.target = self
        settingsMenu.addItem(addFolderPlaylistItem)
        let importPlaylistFileItem = NSMenuItem(title: L("Import Playlist File… (.m3u8, .json)"), action: #selector(importPlaylistFileFromMenu), keyEquivalent: "")
        importPlaylistFileItem.target = self
        settingsMenu.addItem(importPlaylistFileItem)
        let importPlaylistMenuItem = NSMenuItem(title: L("Import Playlist from Link…"), action: #selector(importPlaylistFromMenu), keyEquivalent: "i")
        importPlaylistMenuItem.target = self
        settingsMenu.addItem(importPlaylistMenuItem)
        let resetLocationItem = NSMenuItem(title: L("Reset to Default Location"), action: #selector(resetDownloadLocationFromMenu), keyEquivalent: "")
        resetLocationItem.target = self
        settingsMenu.addItem(resetLocationItem)
        settingsMenu.addItem(NSMenuItem.separator())
        let clearHistoryItem = NSMenuItem(title: L("Clear Listening History"), action: #selector(clearListeningHistoryFromMenu), keyEquivalent: "")
        clearHistoryItem.target = self
        settingsMenu.addItem(clearHistoryItem)
        settingsParent.submenu = settingsMenu
        menu.addItem(settingsParent)

        let isSignedIn = LikedSongsManager.shared.isSignedIn
        let identitySuffix = AccountSessionManager.shared.displayIdentity.map { " (\($0))" } ?? ""
        let signInLabel = isSignedIn
            ? "\(L("Signed In", "Вход выполнен"))\(identitySuffix)"
            : L("Not Signed In", "Вход не выполнен")

        let activeHeader = NSMenuItem(title: L("Google Account (YouTube & YTM)"), action: nil, keyEquivalent: "")
        activeHeader.isEnabled = false
        accountMenu.addItem(activeHeader)

        let accountStatusItem = NSMenuItem(title: signInLabel, action: nil, keyEquivalent: "")
        accountStatusItem.isEnabled = false
        accountMenu.addItem(accountStatusItem)

        if !isSignedIn {
            let signInItem = NSMenuItem(title: L("Sign In with Google…"), action: #selector(signInGoogleFromMenu), keyEquivalent: "")
            signInItem.target = self
            accountMenu.addItem(signInItem)
        } else {
            let switchItem = NSMenuItem(title: L("Switch / Add Google Account…"), action: #selector(signInGoogleFromMenu), keyEquivalent: "")
            switchItem.target = self
            accountMenu.addItem(switchItem)

            let signOutItem = NSMenuItem(title: L("Sign Out…"), action: #selector(confirmResetLoginFromMenu), keyEquivalent: "")
            signOutItem.target = self
            accountMenu.addItem(signOutItem)
        }

        accountMenu.addItem(NSMenuItem.separator())

        let syncHeader = NSMenuItem(title: L("YouTube Music Sync"), action: nil, keyEquivalent: "")
        syncHeader.isEnabled = false
        accountMenu.addItem(syncHeader)

        let syncItem = NSMenuItem(title: L("Sync Playlists & Liked Songs"), action: #selector(syncNowFromMenu), keyEquivalent: "")
        syncItem.isEnabled = isSignedIn
        syncItem.target = self
        accountMenu.addItem(syncItem)

        accountMenu.addItem(NSMenuItem.separator())

        let scrobbleParent = NSMenuItem(title: L("Scrobbling"), action: nil, keyEquivalent: "")
        let scrobbleMenu = NSMenu(title: L("Scrobbling"))
        addScrobbleAccountItems(for: .lastFM, to: scrobbleMenu)
        scrobbleMenu.addItem(NSMenuItem.separator())
        addScrobbleAccountItems(for: .listenBrainz, to: scrobbleMenu)
        scrobbleParent.submenu = scrobbleMenu
        accountMenu.addItem(scrobbleParent)

        let accountParent = NSMenuItem(title: L("Account & Sync"), action: nil, keyEquivalent: "")
        accountParent.submenu = accountMenu
        menu.addItem(accountParent)

        let reloadItem = NSMenuItem(title: L("Reload Player Engine…"), action: #selector(confirmReloadFromMenu), keyEquivalent: "r")
        reloadItem.target = self
        playerMenu.addItem(reloadItem)
        playerMenu.addItem(NSMenuItem.separator())
        let checkUpdatesItem = NSMenuItem(title: L("Check for Updates…", "Проверить обновления…"), action: #selector(checkForUpdatesFromMenu), keyEquivalent: "u")
        checkUpdatesItem.target = self
        playerMenu.addItem(checkUpdatesItem)
        let playerParent = NSMenuItem(title: L("Player"), action: nil, keyEquivalent: "")
        playerParent.submenu = playerMenu
        menu.addItem(playerParent)

        let langParent = NSMenuItem(title: L("Language / Язык"), action: nil, keyEquivalent: "")
        langParent.submenu = makeLanguageSubmenu()
        menu.addItem(langParent)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: L("About Organum…"), action: #selector(openSupportFromMenu), keyEquivalent: ""))

        menu.addItem(NSMenuItem(title: L("Quit Organum"), action: #selector(quitFromMenu), keyEquivalent: "q"))
        
        for item in menu.items {
            if item.target == nil {
                item.target = self
            }
        }
        
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func confirmResetLoginFromMenu() {
        let alert = NSAlert()
        alert.messageText = L("Sign Out of Google?", "Выйти из аккаунта Google?")
        alert.informativeText = L("This clears your saved Google login across both YouTube Music and YouTube Mode.", "Это очистит сохранённый вход Google для YouTube Music и режима YouTube.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("Sign Out", "Выйти"))
        alert.addButton(withTitle: L("Cancel", "Отмена"))
        if alert.runModal() == .alertFirstButtonReturn { resetLoginFromMenu() }
    }

    @objc private func confirmReloadFromMenu() {
        let alert = NSAlert()
        alert.messageText = L("Reload the Player Engine?", "Перезагрузить движок плеера?")
        alert.informativeText = L("Playback may pause briefly while the player reloads.", "Воспроизведение может ненадолго прерваться во время перезагрузки.")
        alert.alertStyle = .informational
        alert.addButton(withTitle: L("Reload", "Обновить"))
        alert.addButton(withTitle: L("Cancel", "Отмена"))
        if alert.runModal() == .alertFirstButtonReturn { reloadFromMenu() }
    }
    
    @objc private func showGestureTutorialFromMenu() {
        NativeGestureTutorialWindowController.shared.showTutorial()
    }

    private func currentDownloadLocationTitle() -> String {
        let custom = UserDefaults.standard.string(forKey: "YTM_downloadsFolder")
        let folder = LocalLibraryManager.shared.musicFolderURL
        if let custom = custom, !custom.isEmpty {
            return "\(folder.path)"
        }
        return "\(L("Default", "По умолчанию")) — \(LocalLibraryManager.shared.defaultMusicFolderURL.path)"
    }

    @objc private func selectDownloadLocationFromMenu() {
        let panel = NSOpenPanel()
        panel.title = L("Select Download Location", "Выбор папки загрузок")
        panel.message = L("Choose where Organum should save downloaded songs. Files already downloaded stay in their current folder.", "Выберите папку для сохранения скачанных треков Organum. Уже загруженные файлы останутся в текущей папке.")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("Select", "Выбрать")
        panel.directoryURL = LocalLibraryManager.shared.musicFolderURL

        panel.begin { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else { return }
            LocalLibraryManager.shared.setMusicFolder(url)
            let msg = String(format: L("Download location set to %@", "Папка загрузок: %@"), url.lastPathComponent)
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: msg)
            if self.panel.isVisible {
                self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
            }
        }
    }

    @objc private func resetDownloadLocationFromMenu() {
        LocalLibraryManager.shared.resetMusicFolderToDefault()
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Download location reset to default", "Папка загрузок сброшена по умолчанию"))
        if panel.isVisible {
            mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
        }
    }

    @objc private func importAudioFilesFromMenu() {
        let panel = NSOpenPanel()
        panel.title = L("Import Audio Files to Download Location", "Импортировать аудиофайлы в папку загрузок")
        panel.prompt = L("Import Music", "Импорт")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .mp3]
        panel.directoryURL = LocalLibraryManager.shared.musicFolderURL

        panel.begin { [weak self] response in
            guard let self = self, response == .OK else { return }
            LocalLibraryManager.shared.importLocalItems(from: panel.urls) { result in
                DispatchQueue.main.async {
                    if let first = result.createdPlaylists.first {
                        let extra = result.createdPlaylists.count > 1 ? " (+\(result.createdPlaylists.count - 1))" : ""
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ \"\(first.name)\"\(extra)")
                    } else {
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ \(result.importedDownloadFiles)")
                    }
                    if self.panel.isVisible {
                        self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
                        self.mainViewController.dynamicIslandPlayer.updateDownloadButtonState()
                    }
                }
            }
        }
    }

    @objc private func addLocalFolderPlaylistFromMenu() {
        let panel = NSOpenPanel()
        panel.title = L("Add Local Songs Folder as Playlist", "Добавить локальную папку как плейлист")
        panel.prompt = L("Add Folder as Playlist", "Добавить папку как плейлист")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard let self = self, response == .OK else { return }
            LocalLibraryManager.shared.importLocalItems(from: panel.urls) { result in
                DispatchQueue.main.async {
                    if let first = result.createdPlaylists.first {
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ \"\(first.name)\" (\(first.trackCount))")
                    } else {
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("No audio files found in selected folder", "В выбранной папке не найдено аудиофайлов"))
                    }
                    if self.panel.isVisible {
                        self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
                    }
                }
            }
        }
    }

    @objc private func clearListeningHistoryFromMenu() {
        let alert = NSAlert()
        alert.messageText = L("Clear Listening History?", "Очистить историю прослушивания?")
        alert.informativeText = L("Are you sure you want to clear your listening history? This action cannot be undone.", "Вы уверены, что хотите очистить историю прослушивания? Это действие нельзя отменить.")
        alert.alertStyle = .warning
        let delBtn = alert.addButton(withTitle: L("Clear History", "Очистить историю"))
        delBtn.hasDestructiveAction = true
        alert.addButton(withTitle: L("Cancel", "Отмена"))
        if alert.runModal() == .alertFirstButtonReturn {
            HistoryManager.shared.clearHistory()
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Listening history cleared", "История прослушивания очищена"))
            if panel.isVisible {
                mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
            }
        }
    }

    @objc private func toggleMasterGestures() {
        EdgeVolumeEngine.shared.isEnabled.toggle()
    }
    
    @objc private func toggleAutoPauseOnDisconnect() {
        AudioRouteMonitor.shared.isAutoPauseOnDisconnectEnabled.toggle()
    }
    
    @objc private func toggleRightEdgeVolume() {
        EdgeVolumeEngine.shared.isRightEdgeVolumeEnabled.toggle()
    }
    
    @objc private func toggleRightCornerTaps() {
        EdgeVolumeEngine.shared.isRightCornerTapsEnabled.toggle()
    }
    
    @objc private func toggleLeftCornerTaps() {
        EdgeVolumeEngine.shared.isLeftCornerTapsEnabled.toggle()
    }
    
    static func makeLanguageMenu(target: AnyObject?, action: Selector) -> NSMenu {
        let langMenu = NSMenu(title: L("Language / Язык"))
        let current = LocalizationManager.shared.currentLanguage
        for lang in AppLanguage.allCases {
            let item = NSMenuItem(title: lang.displayName, action: action, keyEquivalent: "")
            item.representedObject = lang.rawValue
            item.toolTip = "\(lang.displayName) (\(lang.shortCode))"
            item.state = (current == lang) ? .on : .off
            item.target = target
            langMenu.addItem(item)
        }
        return langMenu
    }

    private func makeLanguageSubmenu() -> NSMenu {
        Self.makeLanguageMenu(target: self, action: #selector(selectLanguageFromMenu(_:)))
    }

    @objc private func selectLanguageFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = AppLanguage(rawValue: raw) else { return }
        LocalizationManager.shared.currentLanguage = lang
        AnalyticsManager.shared.trackLanguageChange(lang, source: "context_menu")
        let msg = "✓ \(L("Language", "Язык")): \(lang.displayName)"
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: msg)
    }

    @objc private func checkForUpdatesFromMenu() {
        UpdateManager.shared.checkForUpdates(userInitiated: true)
    }

    @objc private func openSupportFromMenu() {
        let alert = NSAlert()
        alert.messageText = "Organum v\(UpdateManager.shared.currentVersion)"
        alert.informativeText = L(
            """
            Developer: Alexey Egelskiy

            Desktop music player for macOS built upon open-source software (Copyright © 2026 ThreeTen, MIT License).
            """,
            """
            Разработчик: Алексей Егельский (Alexey Egelskiy)

            Музыкальный плеер для macOS на базе открытого исходного кода (Copyright © 2026 ThreeTen, лицензия MIT).
            """
        )
        alert.alertStyle = .informational
        alert.addButton(withTitle: L("OK", "ОК"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func importPlaylistFileFromMenu() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "m3u8") ?? .plainText,
            UTType(filenameExtension: "m3u") ?? .plainText,
            .json
        ]
        panel.prompt = L("Import Playlist", "Импортировать плейлист")

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let fileURL = panel.url else { return }
            do {
                let data = try Data(contentsOf: fileURL)
                let result = try PlaylistFileCodec.decode(data, from: fileURL)
                guard !result.document.tracks.isEmpty else {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("⚠️ No local tracks found in playlist", "⚠️ В плейлисте не найдено локальных треков"))
                    return
                }
                guard let _ = PlaylistManager.shared.importPlaylistFile(result.document) else {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("✕ Couldn't create playlist", "✕ Не удалось создать плейлист"))
                    return
                }
                let skippedNote = result.skippedEntryCount > 0 ? " (-\(result.skippedEntryCount))" : ""
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ \"\(result.document.name)\" (\(result.document.tracks.count))\(skippedNote)")
                if self?.panel.isVisible == true {
                    self?.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
                }
            } catch {
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✕ \(error.localizedDescription)")
            }
        }
    }

    @objc private func importPlaylistFromMenu() {
        let alert = NSAlert()
        alert.window.level = .statusBar + 1
        alert.messageText = L("Import Playlist from Link", "Импортировать плейлист по ссылке")
        alert.informativeText = L("Paste a YouTube Music or YouTube playlist link:", "Вставьте ссылку на плейлист YouTube Music или YouTube:")
        alert.alertStyle = .informational

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        textField.placeholderString = "https://music.youtube.com/playlist?list=..."
        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           clip.contains("list=") || clip.hasPrefix("PL") || clip.hasPrefix("RD") {
            textField.stringValue = clip
        }
        alert.accessoryView = textField
        alert.addButton(withTitle: L("Import", "Импортировать"))
        alert.addButton(withTitle: L("Cancel", "Отмена"))
        alert.window.initialFirstResponder = textField

        if alert.runModal() == .alertFirstButtonReturn {
            let url = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { return }

            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("⏳ Fetching playlist tracks...", "⏳ Загрузка треков плейлиста..."))
            PlaylistManager.shared.importPlaylist(from: url) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .failure(let error):
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⚠️ \(error.localizedDescription)")
                case .success(let info):
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ \"\(info.title)\" (\(info.trackCount))")
                    if self.panel.isVisible {
                        self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
                    }
                }
            }
        }
    }

    // MARK: - YouTube Mode Integration
    @objc func openMusicFromMenu() {
        mainViewController.showFullBrowser()
        if let btn = statusItem.button, !panel.isVisible {
            showPanel(btn)
        }
    }

    @objc private func openLikedSongsFromTrayMenu() {
        mainViewController.showMiniPlayerLibrary(tab: .likedSongs)
        if let btn = statusItem.button, !panel.isVisible {
            showPanel(btn)
        }
    }

    @objc private func openHistoryFromTrayMenu() {
        mainViewController.showMiniPlayerLibrary(tab: .history)
        if let btn = statusItem.button, !panel.isVisible {
            showPanel(btn)
        }
    }

    @objc private func openPlaylistsFromTrayMenu() {
        mainViewController.showMiniPlayerLibrary(tab: .playlists)
        if let btn = statusItem.button, !panel.isVisible {
            showPanel(btn)
        }
    }

    @objc func openYouTubeFromMenu() {
        presentYouTubeWindow()
    }

    @objc func switchToMusicPlayerFromMenu() {
        MainVideoWindowController.shared.closeYouTubeAndReturnToMooziac()
    }

    func showYouTubeContextMenu(_ sender: NSStatusBarButton) {
        let menu = NSMenu()

        let titleItem = NSMenuItem(title: L("Organum YouTube (Active)"), action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(NSMenuItem.separator())

        // Ad Blocker toggle
        let isAdBlock = YouTubeSettings.shared.isAdBlockEnabled
        let adBlockItem = NSMenuItem(title: L("Ad Blocker"), action: #selector(toggleYouTubeAdBlockerFromMenu(_:)), keyEquivalent: "")
        adBlockItem.state = isAdBlock ? .on : .off
        adBlockItem.target = self
        menu.addItem(adBlockItem)

        // SponsorBlock toggle
        let isSponsorBlock = YouTubeSettings.shared.isSponsorBlockEnabled
        let sponsorItem = NSMenuItem(title: L("SponsorBlock (Auto-Skip)"), action: #selector(toggleYouTubeSponsorBlockFromMenu(_:)), keyEquivalent: "")
        sponsorItem.state = isSponsorBlock ? .on : .off
        sponsorItem.target = self
        menu.addItem(sponsorItem)

        // Global Shortcuts toggle
        let isShortcuts = GlobalHotKeyManager.shared.isEnabled
        let shortcutsItem = NSMenuItem(title: L("Global Shortcuts"), action: #selector(toggleYouTubeGlobalShortcutsFromMenu(_:)), keyEquivalent: "")
        shortcutsItem.state = isShortcuts ? .on : .off
        shortcutsItem.target = self
        menu.addItem(shortcutsItem)

        let blockMusicItem = NSMenuItem(
            title: L("Block Apple Music"),
            action: #selector(toggleYouTubeBlockAppleMusicFromMenu(_:)),
            keyEquivalent: ""
        )
        blockMusicItem.state = AppleMusicBlocker.shared.isEnabled ? .on : .off
        blockMusicItem.target = self
        menu.addItem(blockMusicItem)

        if !GlobalHotKeyManager.shared.isAccessibilityGranted {
            let axItem = NSMenuItem(
                title: L("Enable Hardware Media Keys…", "Включить медиаклавиши…"),
                action: #selector(requestMediaKeyAccessibilityFromMenu),
                keyEquivalent: ""
            )
            axItem.target = self
            menu.addItem(axItem)
        }

        menu.addItem(NSMenuItem.separator())

        // Video Quality Submenu
        let qualityParent = NSMenuItem(title: L("Video Quality"), action: nil, keyEquivalent: "")
        let qualityMenu = NSMenu(title: L("Video Quality"))
        let qualities: [(String, VideoQuality)] = [
            (L("Auto (Recommended)", "Авто (рекомендуется)"), .auto),
            ("4K Ultra HD (2160p)", .uhd2160),
            ("1440p QHD", .qhd1440),
            ("1080p Full HD", .fhd1080),
            ("720p HD", .hd720)
        ]
        let currentQuality = VideoPlayerCoordinator.shared.currentState.currentQuality
        for (qTitle, qVal) in qualities {
            let qItem = NSMenuItem(title: qTitle, action: #selector(selectYouTubeQualityFromMenu(_:)), keyEquivalent: "")
            qItem.representedObject = qVal.rawValue
            qItem.state = (currentQuality == qVal) ? .on : .off
            qItem.target = self
            qualityMenu.addItem(qItem)
        }
        qualityParent.submenu = qualityMenu
        menu.addItem(qualityParent)

        // Playback Speed Submenu
        let speedParent = NSMenuItem(title: L("Playback Speed"), action: nil, keyEquivalent: "")
        let speedMenu = NSMenu(title: L("Playback Speed"))
        let speeds: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        let currentSpeed = VideoPlayerCoordinator.shared.currentState.playbackRate
        for sp in speeds {
            let label = sp == 1.0 ? L("1.0× (Normal)", "1.0× (Обычная)") : String(format: "%.2f×", sp)
            let spItem = NSMenuItem(title: label, action: #selector(selectYouTubeSpeedFromMenu(_:)), keyEquivalent: "")
            spItem.representedObject = sp
            spItem.state = (abs(currentSpeed - sp) < 0.05) ? .on : .off
            spItem.target = self
            speedMenu.addItem(spItem)
        }
        speedParent.submenu = speedMenu
        menu.addItem(speedParent)

        // Trackpad Gestures Submenu for YouTube
        let gestureParent = NSMenuItem(title: L("Trackpad Gestures"), action: nil, keyEquivalent: "")
        let gestureMenu = NSMenu(title: L("Trackpad Gestures"))

        for gesture in GestureType.allCases {
            let action = GestureMappingManager.shared.getYouTubeAction(for: gesture)
            let item = NSMenuItem(title: "\(gesture.displayName) → \(action.displayName)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            gestureMenu.addItem(item)
        }
        gestureMenu.addItem(NSMenuItem.separator())
        let edgeItem = NSMenuItem(title: L("Right Edge Slide → Volume Up/Down", "Свайп по правому краю → Громкость"), action: nil, keyEquivalent: "")
        edgeItem.isEnabled = false
        gestureMenu.addItem(edgeItem)
        let menuBarScrollItem = NSMenuItem(title: L("Menu Bar Scroll → Volume Up/Down", "Прокрутка на иконке в трее → Громкость"), action: nil, keyEquivalent: "")
        menuBarScrollItem.isEnabled = false
        gestureMenu.addItem(menuBarScrollItem)

        gestureParent.submenu = gestureMenu
        menu.addItem(gestureParent)

        let langParent = NSMenuItem(title: L("Language / Язык"), action: nil, keyEquivalent: "")
        langParent.submenu = makeLanguageSubmenu()
        menu.addItem(langParent)

        menu.addItem(NSMenuItem.separator())

        let switchItem = NSMenuItem(title: L("Switch to Music Player"), action: #selector(switchToMusicPlayerFromMenu), keyEquivalent: "")
        switchItem.target = self
        menu.addItem(switchItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: L("Quit Organum"), action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleYouTubeAdBlockerFromMenu(_ sender: NSMenuItem) {
        let newState = !YouTubeSettings.shared.isAdBlockEnabled
        YouTubeSettings.shared.isAdBlockEnabled = newState
        sender.state = newState ? .on : .off
        if #available(macOS 15.4, *) {
            Task { @MainActor in
                await WebExtensionManager.shared.setAdBlockExtensionsEnabled(newState)
            }
        }
        let msg = newState
            ? L("✓ Ad Blocker: Enabled", "✓ Блокировка рекламы: Вкл")
            : L("Ad Blocker: Disabled", "Блокировка рекламы: Выкл")
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: msg)
        MainVideoWindowController.shared.reconfigureAndReload()
    }

    @objc private func toggleYouTubeSponsorBlockFromMenu(_ sender: NSMenuItem) {
        let newState = !YouTubeSettings.shared.isSponsorBlockEnabled
        YouTubeSettings.shared.isSponsorBlockEnabled = newState
        sender.state = newState ? .on : .off
        let msg = newState
            ? L("✓ SponsorBlock: Enabled", "✓ SponsorBlock: Вкл")
            : L("SponsorBlock: Disabled", "SponsorBlock: Выкл")
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: msg)
        MainVideoWindowController.shared.reconfigureAndReload()
    }

    @objc private func selectYouTubeQualityFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let quality = VideoQuality(rawValue: raw) else { return }
        VideoPlayerCoordinator.shared.setQuality(quality)
        FloatingHUDWindowController.shared.showCustomTextOverlay(
            text: String(format: L("Quality: %@", "Качество: %@"), quality.displayName)
        )
    }

    @objc private func selectYouTubeSpeedFromMenu(_ sender: NSMenuItem) {
        guard let speed = sender.representedObject as? Double else { return }
        VideoPlayerCoordinator.shared.setPlaybackSpeed(speed)
        let speedStr = String(format: "%.2f×", speed)
        FloatingHUDWindowController.shared.showCustomTextOverlay(
            text: String(format: L("Speed: %@", "Скорость: %@"), speedStr)
        )
    }

    @objc private func toggleYouTubeGlobalShortcutsFromMenu(_ sender: NSMenuItem) {
        let newState = !GlobalHotKeyManager.shared.isEnabled
        GlobalHotKeyManager.shared.isEnabled = newState
        sender.state = newState ? .on : .off
        let msg = newState
            ? L("✓ Global Shortcuts: Enabled", "✓ Глобальные клавиши: Вкл")
            : L("Global Shortcuts: Disabled", "Глобальные клавиши: Выкл")
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: msg)
    }

    @objc private func toggleYouTubeBlockAppleMusicFromMenu(_ sender: NSMenuItem) {
        let newState = !AppleMusicBlocker.shared.isEnabled
        AppleMusicBlocker.shared.isEnabled = newState
        sender.state = newState ? .on : .off
        let msg = newState
            ? L("✓ Block Apple Music: Enabled", "✓ Блокировка Apple Music: Вкл")
            : L("Block Apple Music: Disabled", "Блокировка Apple Music: Выкл")
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: msg)
    }

    @objc private func requestMediaKeyAccessibilityFromMenu() {
        GlobalHotKeyManager.shared.requestAccessibilityAccess()
    }

    private func makeMusicAudioQualitySubmenu() -> NSMenu {
        let sub = NSMenu(title: L("Audio Quality", "Качество звука"))
        let current = MusicAudioQuality.current
        for q in MusicAudioQuality.allCases {
            let item = NSMenuItem(title: q.displayName, action: #selector(selectMusicAudioQualityFromMenu(_:)), keyEquivalent: "")
            item.representedObject = q.rawValue
            item.state = (q == current) ? .on : .off
            item.target = self
            sub.addItem(item)
        }
        return sub
    }

    @objc private func selectMusicAudioQualityFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let q = MusicAudioQuality(rawValue: raw) else { return }
        MusicAudioQuality.current = q
        AnalyticsManager.shared.trackAudioQualityChange(q)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
            text: "\(L("Audio", "Звук")): \(q.shortName)"
        )
    }
}
