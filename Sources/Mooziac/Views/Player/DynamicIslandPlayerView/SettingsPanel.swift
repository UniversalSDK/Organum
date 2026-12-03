import AppKit

// MARK: - Minimal Native Settings Link Button
final class SettingsLinkButton: NSButton {
    var normalColor: NSColor = NSColor(white: 0.55, alpha: 0.6) {
        didSet { updateAttributedTitle() }
    }
    var hoverColor: NSColor = NSColor(white: 0.95, alpha: 1.0) {
        didSet { updateAttributedTitle() }
    }
    private var isHovered: Bool = false {
        didSet { updateAttributedTitle() }
    }
    private var trackingArea: NSTrackingArea?

    init(title: String, alignment: NSTextAlignment = .center, fontSize: CGFloat = 10.5) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        focusRingType = .none
        self.alignment = alignment
        font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        updateAttributedTitle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let size = attributedTitle.size()
        return NSSize(width: ceil(size.width), height: max(14, ceil(size.height)))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea = trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override var isHighlighted: Bool {
        didSet { updateAttributedTitle() }
    }

    func updateAttributedTitle() {
        let color: NSColor
        if isHighlighted {
            color = hoverColor.withAlphaComponent(0.7)
        } else if isHovered {
            color = hoverColor
        } else {
            color = normalColor
        }
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = alignment
        let attr = NSAttributedString(
            string: title,
            attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 9.5, weight: .regular),
                .foregroundColor: color,
                .paragraphStyle: paragraphStyle
            ]
        )
        attributedTitle = attr
    }
}

extension DynamicIslandPlayerView {

    var downloadsOrderKey: String { "MooziacDownloadsCustomOrder" }
    var likedSongsOrderKey: String { "MooziacLikedSongsCustomOrder" }
    var historyOrderKey: String { "MooziacHistoryCustomOrder" }

    var isLibrarySearchActive: Bool {
        let q = playlistSearchField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !q.isEmpty
    }

    func setupSettingsContainerView() {
        settingsContainerView.translatesAutoresizingMaskIntoConstraints = false
        settingsContainerView.wantsLayer = true
        settingsContainerView.layer?.backgroundColor = NSColor.clear.cgColor
        settingsContainerView.layer?.masksToBounds = true
        settingsContainerView.isHidden = true

        // -------------------------
        // 1. MAIN PREFERENCES VIEW
        // -------------------------
        settingsHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        settingsHeaderLabel.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        settingsHeaderLabel.textColor = NSColor(white: 0.92, alpha: 1.0)
        settingsHeaderLabel.isEditable = false
        settingsHeaderLabel.isSelectable = false
        settingsHeaderLabel.refusesFirstResponder = true

        featuresSectionLabel.translatesAutoresizingMaskIntoConstraints = false
        featuresSectionLabel.font = NSFont.systemFont(ofSize: 9, weight: .bold)
        featuresSectionLabel.stringValue = L("PLAYER PREFERENCES", "НАСТРОЙКИ ПЛЕЕРА")
        featuresSectionLabel.isEditable = false
        featuresSectionLabel.isSelectable = false
        featuresSectionLabel.refusesFirstResponder = true

        let themeRow = makeThemeFeatureRow()
        let progressRow = makeProgressStyleFeatureRow()
        let audioQualityRow = makeAudioQualityFeatureRow()

        let loudnessRow = makeFeatureRow(
            icon: "speaker.wave.2.fill",
            title: L("Loudness Leveling", "Выравнивание громкости"),
            description: L("Consistent volume across tracks", "Стабильная громкость между треками"),
            isOn: AppVolumeManager.shared.isLoudnessNormalizationEnabled,
            toggle: loudnessToggle,
            onToggle: { AppVolumeManager.shared.isLoudnessNormalizationEnabled = $0 }
        )
        let gesturesRow = makeFeatureRow(
            icon: "hand.tap",
            title: L("Edge Gestures", "Жесты по краям"),
            description: L("Edge swipes and trackpad taps", "Свайпы по краям и жесты трекпада"),
            isOn: EdgeVolumeEngine.shared.isEnabled,
            toggle: masterGesturesToggle,
            onToggle: { EdgeVolumeEngine.shared.isEnabled = $0 }
        )
        let lyricsRow = makeFeatureRow(
            icon: "quote.bubble",
            title: L("Live Lyric Flow", "Бегущий текст песни"),
            description: L("Realtime synchronized lyric bar", "Синхронизированный текст в меню-баре"),
            isOn: CenteredMenuBarLyricsWindowController.shared.isEnabled,
            toggle: lyricsToggle,
            onToggle: { CenteredMenuBarLyricsWindowController.shared.isEnabled = $0 }
        )
        let discordRow = makeFeatureRow(
            icon: "number",
            title: L("Discord Status", "Статус в Discord"),
            description: L("Broadcast live track on Discord", "Показывать текущий трек в Discord"),
            isOn: DiscordRPCManager.shared.isEnabled,
            toggle: discordToggle,
            onToggle: { DiscordRPCManager.shared.isEnabled = $0 }
        )

        let featuresStack = NSStackView(views: [themeRow, progressRow, audioQualityRow, loudnessRow, gesturesRow, lyricsRow, discordRow])
        featuresStack.orientation = .vertical
        featuresStack.alignment = .leading
        featuresStack.spacing = 3
        featuresStack.translatesAutoresizingMaskIntoConstraints = false

        // -------------------------
        // BOTTOM UTILITY BAR: Author (Left) | vX.X.X · Updates (Center) | About (Right)
        // -------------------------
        let utilityContainer = NSView()
        utilityContainer.translatesAutoresizingMaskIntoConstraints = false

        let rateButton = SettingsLinkButton(title: L("Alexey Egelskiy", "Алексей Егельский"), alignment: .left, fontSize: 9.5)
        rateButton.translatesAutoresizingMaskIntoConstraints = false
        rateButton.toolTip = L("Developer: Alexey Egelskiy", "Разработчик: Алексей Егельский")
        rateButton.target = self
        rateButton.action = #selector(handleRateMooziacTapped)
        rateButton.setContentHuggingPriority(.required, for: .horizontal)
        rateButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        settingsRateButton = rateButton

        let versionLabel = NSTextField(labelWithString: "v\(UpdateManager.shared.currentVersion)")
        versionLabel.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        versionLabel.alignment = .center
        versionLabel.isEditable = false
        versionLabel.isSelectable = false
        versionLabel.refusesFirstResponder = true
        versionLabel.drawsBackground = false
        versionLabel.isBordered = false
        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        versionLabel.setContentHuggingPriority(.required, for: .horizontal)
        versionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        settingsVersionLabel = versionLabel

        let updateButton = SettingsLinkButton(title: "↻ \(L("Updates", "Обновления"))", alignment: .center, fontSize: 9.5)
        updateButton.identifier = NSUserInterfaceItemIdentifier("SettingsUpdateButton")
        updateButton.translatesAutoresizingMaskIntoConstraints = false
        updateButton.toolTip = L("Check for Updates…", "Проверить обновления…")
        updateButton.target = self
        updateButton.action = #selector(handleCheckForUpdatesTapped)
        updateButton.setContentHuggingPriority(.required, for: .horizontal)
        updateButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let centerUtilityStack = NSStackView(views: [versionLabel, updateButton])
        centerUtilityStack.orientation = .horizontal
        centerUtilityStack.alignment = .centerY
        centerUtilityStack.spacing = 6
        centerUtilityStack.translatesAutoresizingMaskIntoConstraints = false

        let supportButton = SettingsLinkButton(title: L("About", "О приложении"), alignment: .right, fontSize: 9.5)
        supportButton.translatesAutoresizingMaskIntoConstraints = false
        supportButton.toolTip = L("About Organum & License", "Об Organum и лицензии")
        supportButton.target = self
        supportButton.action = #selector(handleSupportTapped)
        supportButton.setContentHuggingPriority(.required, for: .horizontal)
        supportButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        settingsSupportButton = supportButton

        utilityContainer.addSubview(rateButton)
        utilityContainer.addSubview(centerUtilityStack)
        utilityContainer.addSubview(supportButton)

        let utilityCenterX = centerUtilityStack.centerXAnchor.constraint(equalTo: utilityContainer.centerXAnchor)
        utilityCenterX.priority = .defaultHigh

        NSLayoutConstraint.activate([
            utilityCenterX,
            centerUtilityStack.centerYAnchor.constraint(equalTo: utilityContainer.centerYAnchor),

            rateButton.leadingAnchor.constraint(equalTo: utilityContainer.leadingAnchor, constant: 6),
            rateButton.centerYAnchor.constraint(equalTo: utilityContainer.centerYAnchor),
            rateButton.trailingAnchor.constraint(lessThanOrEqualTo: centerUtilityStack.leadingAnchor, constant: -6),

            supportButton.trailingAnchor.constraint(equalTo: utilityContainer.trailingAnchor, constant: -6),
            supportButton.centerYAnchor.constraint(equalTo: utilityContainer.centerYAnchor),
            supportButton.leadingAnchor.constraint(greaterThanOrEqualTo: centerUtilityStack.trailingAnchor, constant: 6),

            utilityContainer.heightAnchor.constraint(equalToConstant: 16)
        ])

        NotificationCenter.default.addObserver(forName: NSNotification.Name("YTM_playerDesignChanged"), object: nil, queue: .main) { [weak self] _ in
            self?.updateSettingsUpdateButtonStyle()
        }

        let currentLang = LocalizationManager.shared.currentLanguage
        let languageButton = SettingsLinkButton(
            title: "🌐 \(currentLang.shortCode)",
            alignment: .right,
            fontSize: 9.5
        )
        languageButton.translatesAutoresizingMaskIntoConstraints = false
        languageButton.toolTip = "\(L("Switch Language", "Выбрать язык")) (\(currentLang.displayName))"
        languageButton.target = self
        languageButton.action = #selector(handleLanguageToggleTapped)
        languageButton.setContentHuggingPriority(.required, for: .horizontal)
        languageButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        settingsLanguageButton = languageButton

        let featuresHeaderRow = NSView()
        featuresHeaderRow.translatesAutoresizingMaskIntoConstraints = false
        featuresHeaderRow.addSubview(featuresSectionLabel)
        featuresHeaderRow.addSubview(languageButton)
        NSLayoutConstraint.activate([
            featuresHeaderRow.heightAnchor.constraint(equalToConstant: 14),
            featuresSectionLabel.leadingAnchor.constraint(equalTo: featuresHeaderRow.leadingAnchor),
            featuresSectionLabel.centerYAnchor.constraint(equalTo: featuresHeaderRow.centerYAnchor),
            languageButton.trailingAnchor.constraint(equalTo: featuresHeaderRow.trailingAnchor, constant: -4),
            languageButton.centerYAnchor.constraint(equalTo: featuresHeaderRow.centerYAnchor),
            languageButton.leadingAnchor.constraint(greaterThanOrEqualTo: featuresSectionLabel.trailingAnchor, constant: 8)
        ])

        let mainStack = NSStackView(views: [
            featuresHeaderRow,
            featuresStack,
            utilityContainer
        ])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 6
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.identifier = NSUserInterfaceItemIdentifier("MainSettingsStack")

        // -------------------------
        // 2. ADD TO PLAYLIST PICKER (Clean Vertical List with Search)
        // -------------------------
        let subView = NSView()
        subView.translatesAutoresizingMaskIntoConstraints = false
        subView.wantsLayer = true
        subView.layer?.masksToBounds = false
        subView.isHidden = true
        subView.identifier = NSUserInterfaceItemIdentifier("PlaylistSubView")

        playlistSectionLabel.translatesAutoresizingMaskIntoConstraints = false
        playlistSectionLabel.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        playlistSectionLabel.stringValue = L("PLAYLISTS", "ПЛЕЙЛИСТЫ")
        playlistSectionLabel.isEditable = false
        playlistSectionLabel.isSelectable = false
        playlistSectionLabel.refusesFirstResponder = true
        playlistSectionLabel.isHidden = true
        let sectionClick = NSClickGestureRecognizer(target: self, action: #selector(handleSectionLabelClicked))
        playlistSectionLabel.addGestureRecognizer(sectionClick)

        libraryNavContainer.translatesAutoresizingMaskIntoConstraints = false
        libraryNavContainer.wantsLayer = true
        libraryNavContainer.layer?.backgroundColor = NSColor.clear.cgColor
        libraryNavContainer.layer?.borderWidth = 0

        libraryNavStack.orientation = .horizontal
        libraryNavStack.alignment = .centerY
        libraryNavStack.distribution = .fillEqually
        libraryNavStack.spacing = 6
        libraryNavStack.translatesAutoresizingMaskIntoConstraints = false
        libraryNavContainer.addSubview(libraryNavStack)

        libraryNavButtons = LibraryTab.allCases.map { tab in
            let btn = LibraryNavButton(tab: tab)
            btn.target = self
            btn.action = #selector(handleLibraryNavTapped(_:))
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 48).isActive = true
            libraryNavStack.addArrangedSubview(btn)
            return btn
        }
        libraryNavButtons.first?.isSelected = true

        librarySectionHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        librarySectionHeaderLabel.font = NSFont.systemFont(ofSize: 9, weight: .bold)
        librarySectionHeaderLabel.textColor = NSColor(white: 0.55, alpha: 1.0)
        librarySectionHeaderLabel.isEditable = false
        librarySectionHeaderLabel.isSelectable = false
        librarySectionHeaderLabel.refusesFirstResponder = true

        downloadsPlayAllButton.translatesAutoresizingMaskIntoConstraints = false
        let dlPlayConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        downloadsPlayAllButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play All")?.withSymbolConfiguration(dlPlayConfig)
        downloadsPlayAllButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        downloadsPlayAllButton.toolTip = L("Play All Downloads", "Воспроизвести все загрузки")
        downloadsPlayAllButton.target = self
        downloadsPlayAllButton.action = #selector(handleDownloadsPlayAllTapped)
        downloadsPlayAllButton.isHidden = true
        downloadsPlayAllButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        downloadsPlayAllButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        downloadsShuffleButton.translatesAutoresizingMaskIntoConstraints = false
        let dlShuffleConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        downloadsShuffleButton.image = NSImage(systemSymbolName: "shuffle", accessibilityDescription: "Shuffle")?.withSymbolConfiguration(dlShuffleConfig)
        downloadsShuffleButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        downloadsShuffleButton.toolTip = L("Shuffle Downloads", "Перемешать загрузки")
        downloadsShuffleButton.target = self
        downloadsShuffleButton.action = #selector(handleDownloadsShuffleTapped)
        downloadsShuffleButton.isHidden = true
        downloadsShuffleButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        downloadsShuffleButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        likedPlayAllButton.translatesAutoresizingMaskIntoConstraints = false
        let likedPlayConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        likedPlayAllButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play All")?.withSymbolConfiguration(likedPlayConfig)
        likedPlayAllButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        likedPlayAllButton.toolTip = L("Play All Liked Songs", "Воспроизвести понравившиеся")
        likedPlayAllButton.target = self
        likedPlayAllButton.action = #selector(handleLikedSongsPlayAllTapped)
        likedPlayAllButton.isHidden = true
        likedPlayAllButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        likedPlayAllButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        likedShuffleButton.translatesAutoresizingMaskIntoConstraints = false
        let likedShuffleConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        likedShuffleButton.image = NSImage(systemSymbolName: "shuffle", accessibilityDescription: "Shuffle")?.withSymbolConfiguration(likedShuffleConfig)
        likedShuffleButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        likedShuffleButton.toolTip = L("Shuffle Liked Songs", "Перемешать понравившиеся")
        likedShuffleButton.target = self
        likedShuffleButton.action = #selector(handleLikedSongsShuffleTapped)
        likedShuffleButton.isHidden = true
        likedShuffleButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        likedShuffleButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        historyPlayAllButton.translatesAutoresizingMaskIntoConstraints = false
        let historyPlayConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        historyPlayAllButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play All")?.withSymbolConfiguration(historyPlayConfig)
        historyPlayAllButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        historyPlayAllButton.toolTip = L("Play All History", "Воспроизвести всю историю")
        historyPlayAllButton.target = self
        historyPlayAllButton.action = #selector(handleHistoryPlayAllTapped)
        historyPlayAllButton.isHidden = true
        historyPlayAllButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        historyPlayAllButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        historyShuffleButton.translatesAutoresizingMaskIntoConstraints = false
        let historyShuffleConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        historyShuffleButton.image = NSImage(systemSymbolName: "shuffle", accessibilityDescription: "Shuffle")?.withSymbolConfiguration(historyShuffleConfig)
        historyShuffleButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        historyShuffleButton.toolTip = L("Shuffle History", "Перемешать историю")
        historyShuffleButton.target = self
        historyShuffleButton.action = #selector(handleHistoryShuffleTapped)
        historyShuffleButton.isHidden = true
        historyShuffleButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        historyShuffleButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        upNextSaveButton.translatesAutoresizingMaskIntoConstraints = false
        let upNextSaveConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        upNextSaveButton.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Save queue as playlist")?.withSymbolConfiguration(upNextSaveConfig)
        upNextSaveButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        upNextSaveButton.toolTip = L("Save Queue as Playlist", "Сохранить очередь как плейлист")
        upNextSaveButton.target = self
        upNextSaveButton.action = #selector(handleUpNextSaveTapped)
        upNextSaveButton.isHidden = true
        upNextSaveButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        upNextSaveButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        upNextRadioButton.translatesAutoresizingMaskIntoConstraints = false
        let upNextRadioConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        upNextRadioButton.image = NSImage(systemSymbolName: "dot.radiowaves.left.and.right", accessibilityDescription: "Autoplay radio")?.withSymbolConfiguration(upNextRadioConfig)
        upNextRadioButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        upNextRadioButton.toolTip = L("Keep Playing Similar Songs (Autoplay Radio)", "Похожие треки (авторадио)")
        upNextRadioButton.target = self
        upNextRadioButton.action = #selector(handleUpNextRadioTapped)
        upNextRadioButton.isHidden = true
        upNextRadioButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        upNextRadioButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistDetailBackButton.translatesAutoresizingMaskIntoConstraints = false
        let backConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        playlistDetailBackButton.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: "Back")?.withSymbolConfiguration(backConfig)
        playlistDetailBackButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        playlistDetailBackButton.toolTip = L("Back to playlists", "Назад к плейлистам")
        playlistDetailBackButton.target = self
        playlistDetailBackButton.action = #selector(handleBackFromPlaylistDetail)
        playlistDetailBackButton.isHidden = true
        playlistDetailBackButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistDetailBackButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistDetailPlayAllButton.translatesAutoresizingMaskIntoConstraints = false
        let playConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        playlistDetailPlayAllButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play All")?.withSymbolConfiguration(playConfig)
        playlistDetailPlayAllButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        playlistDetailPlayAllButton.toolTip = L("Play All", "Воспроизвести всё")
        playlistDetailPlayAllButton.target = self
        playlistDetailPlayAllButton.action = #selector(handlePlayPlaylistFromDetail)
        playlistDetailPlayAllButton.isHidden = true
        playlistDetailPlayAllButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistDetailPlayAllButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistDetailShuffleButton.translatesAutoresizingMaskIntoConstraints = false
        let shuffleConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        playlistDetailShuffleButton.image = NSImage(systemSymbolName: "shuffle", accessibilityDescription: "Shuffle")?.withSymbolConfiguration(shuffleConfig)
        playlistDetailShuffleButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        playlistDetailShuffleButton.toolTip = L("Shuffle", "Перемешать")
        playlistDetailShuffleButton.target = self
        playlistDetailShuffleButton.action = #selector(handleShufflePlaylistFromDetail)
        playlistDetailShuffleButton.isHidden = true
        playlistDetailShuffleButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistDetailShuffleButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistDetailDownloadAllButton.translatesAutoresizingMaskIntoConstraints = false
        let dlAllConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        playlistDetailDownloadAllButton.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: "Download All Tracks")?.withSymbolConfiguration(dlAllConfig)
        playlistDetailDownloadAllButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        playlistDetailDownloadAllButton.toolTip = L("Download All Tracks", "Скачать все треки")
        playlistDetailDownloadAllButton.target = self
        playlistDetailDownloadAllButton.action = #selector(handleDownloadAllFromDetailHeader)
        playlistDetailDownloadAllButton.isHidden = true
        playlistDetailDownloadAllButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistDetailDownloadAllButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistDetailCreateButton.translatesAutoresizingMaskIntoConstraints = false
        let createConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        playlistDetailCreateButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Create New Playlist")?.withSymbolConfiguration(createConfig)
        playlistDetailCreateButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        playlistDetailCreateButton.toolTip = L("Create New Playlist", "Создать плейлист")
        playlistDetailCreateButton.target = self
        playlistDetailCreateButton.action = #selector(handleCreateNewPlaylistFromHeader)
        playlistDetailCreateButton.isBordered = false
        playlistDetailCreateButton.wantsLayer = true
        playlistDetailCreateButton.layer?.cornerRadius = 5
        playlistDetailCreateButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        playlistDetailCreateButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        playlistDetailDeleteButton.translatesAutoresizingMaskIntoConstraints = false
        let deleteConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        playlistDetailDeleteButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete Playlist")?.withSymbolConfiguration(deleteConfig)
        playlistDetailDeleteButton.contentTintColor = NSColor(red: 0.95, green: 0.35, blue: 0.35, alpha: 1.0)
        playlistDetailDeleteButton.toolTip = L("Delete Playlist", "Удалить плейлист")
        playlistDetailDeleteButton.target = self
        playlistDetailDeleteButton.action = #selector(handleDeletePlaylistFromHeader)
        playlistDetailDeleteButton.isHidden = true
        playlistDetailDeleteButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistDetailDeleteButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistDetailAddButton.translatesAutoresizingMaskIntoConstraints = false
        let addConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        playlistDetailAddButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add Current Song")?.withSymbolConfiguration(addConfig)
        playlistDetailAddButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        playlistDetailAddButton.toolTip = L("Add Currently Playing Song", "Добавить текущий трек")
        playlistDetailAddButton.target = self
        playlistDetailAddButton.action = #selector(handleAddCurrentSongToDetailPlaylist)
        playlistDetailAddButton.isHidden = true
        playlistDetailAddButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistDetailAddButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistDetailRenameButton.translatesAutoresizingMaskIntoConstraints = false
        let renameConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        playlistDetailRenameButton.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Rename Playlist")?.withSymbolConfiguration(renameConfig)
        playlistDetailRenameButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        playlistDetailRenameButton.toolTip = L("Rename Playlist", "Переименовать плейлист")
        playlistDetailRenameButton.target = self
        playlistDetailRenameButton.action = #selector(handleRenamePlaylistFromDetailHeader)
        playlistDetailRenameButton.isHidden = true
        playlistDetailRenameButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistDetailRenameButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistImportButton.translatesAutoresizingMaskIntoConstraints = false
        let importConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        playlistImportButton.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Import Playlist")?.withSymbolConfiguration(importConfig)
        playlistImportButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        playlistImportButton.toolTip = L("Import Playlist or Local Folder", "Импортировать плейлист или папку")
        playlistImportButton.target = self
        playlistImportButton.action = #selector(handleImportPlaylistTapped)
        playlistImportButton.isBordered = false
        playlistImportButton.wantsLayer = true
        playlistImportButton.layer?.cornerRadius = 5
        playlistImportButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        playlistImportButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        playlistDetailExportButton.translatesAutoresizingMaskIntoConstraints = false
        let exportConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        playlistDetailExportButton.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Export Playlist")?.withSymbolConfiguration(exportConfig)
        playlistDetailExportButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        playlistDetailExportButton.toolTip = L("Export Playlist (.m3u8, .json)", "Экспорт плейлиста (.m3u8, .json)")
        playlistDetailExportButton.target = self
        playlistDetailExportButton.action = #selector(handleExportPlaylistFromDetail)
        playlistDetailExportButton.isHidden = true
        playlistDetailExportButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistDetailExportButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistSearchToggleButton.translatesAutoresizingMaskIntoConstraints = false
        let searchToggleConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        playlistSearchToggleButton.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search Playlists")?.withSymbolConfiguration(searchToggleConfig)
        playlistSearchToggleButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        playlistSearchToggleButton.toolTip = L("Search Playlists", "Поиск плейлистов")
        playlistSearchToggleButton.target = self
        playlistSearchToggleButton.action = #selector(handlePlaylistSearchToggle)
        playlistSearchToggleButton.isBordered = false
        playlistSearchToggleButton.wantsLayer = true
        playlistSearchToggleButton.layer?.cornerRadius = 5
        playlistSearchToggleButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        playlistSearchToggleButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        playlistBulkDeleteButton.translatesAutoresizingMaskIntoConstraints = false
        let bulkDelConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        playlistBulkDeleteButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete Selected Playlists")?.withSymbolConfiguration(bulkDelConfig)
        playlistBulkDeleteButton.contentTintColor = NSColor(red: 0.95, green: 0.35, blue: 0.35, alpha: 1.0)
        playlistBulkDeleteButton.toolTip = L("Delete Selected Playlists", "Удалить выбранные плейлисты")
        playlistBulkDeleteButton.target = self
        playlistBulkDeleteButton.action = #selector(handleBulkDeletePlaylists)
        playlistBulkDeleteButton.isHidden = true
        playlistBulkDeleteButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        playlistBulkDeleteButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        playlistSelectionDoneButton.translatesAutoresizingMaskIntoConstraints = false
        playlistSelectionDoneButton.title = L("Done", "Готово")
        playlistSelectionDoneButton.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        playlistSelectionDoneButton.contentTintColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        playlistSelectionDoneButton.toolTip = L("Exit Selection Mode", "Выйти из режима выбора")
        playlistSelectionDoneButton.target = self
        playlistSelectionDoneButton.action = #selector(handleTogglePlaylistSelectionMode)
        playlistSelectionDoneButton.isBordered = false
        playlistSelectionDoneButton.wantsLayer = true
        playlistSelectionDoneButton.layer?.cornerRadius = 11
        playlistSelectionDoneButton.layer?.borderWidth = 1.0
        playlistSelectionDoneButton.layer?.borderColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.35).cgColor
        playlistSelectionDoneButton.layer?.backgroundColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.12).cgColor
        playlistSelectionDoneButton.isHidden = true
        playlistSelectionDoneButton.heightAnchor.constraint(equalToConstant: 22).isActive = true
        playlistSelectionDoneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true

        let subHeaderSpacer = NSView()
        subHeaderSpacer.translatesAutoresizingMaskIntoConstraints = false
        subHeaderSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let subHeaderStack = NSStackView(views: [
            playlistDetailBackButton,
            playlistSectionLabel,
            subHeaderSpacer
        ])
        subHeaderStack.orientation = .horizontal
        subHeaderStack.alignment = .centerY
        subHeaderStack.spacing = 8
        subHeaderStack.translatesAutoresizingMaskIntoConstraints = false
        playlistHeaderStack = subHeaderStack

        let actionsTrailingStack = NSStackView(views: [
            playlistDetailCreateButton,
            playlistImportButton,
            downloadsPlayAllButton,
            downloadsShuffleButton,
            likedPlayAllButton,
            likedShuffleButton,
            historyPlayAllButton,
            historyShuffleButton,
            upNextRadioButton,
            upNextSaveButton,
            playlistBulkDeleteButton,
            playlistSelectionDoneButton,
            playlistDetailPlayAllButton,
            playlistDetailShuffleButton,
            playlistDetailDownloadAllButton,
            playlistDetailRenameButton,
            playlistDetailExportButton,
            playlistDetailAddButton,
            playlistDetailDeleteButton
        ])
        actionsTrailingStack.orientation = .horizontal
        actionsTrailingStack.alignment = .centerY
        actionsTrailingStack.spacing = 6
        actionsTrailingStack.translatesAutoresizingMaskIntoConstraints = false
        playlistActionRowStack = actionsTrailingStack

        // Search Field
        let playlistSearch = GlassSearchField()
        playlistSearch.translatesAutoresizingMaskIntoConstraints = false
        playlistSearch.placeholderString = L("Search your library…", "Поиск в библиотеке…")
        playlistSearch.identifier = NSUserInterfaceItemIdentifier("PlaylistPickerSearch")
        playlistSearch.target = self
        playlistSearch.action = #selector(handlePlaylistSearchChanged(_:))
        playlistSearch.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        playlistSearch.applyPlaylistContainerStyle(tone: currentSettingsTone())
        playlistSearch.wantsLayer = true
        playlistSearch.layer?.shadowColor = NSColor.black.cgColor
        playlistSearch.layer?.shadowOpacity = 0.22
        playlistSearch.layer?.shadowRadius = 5
        playlistSearch.layer?.shadowOffset = CGSize(width: 0, height: 1)
        if let searchCell = playlistSearch.cell as? NSSearchFieldCell {
            let iconCell = NSButtonCell()
            let iconConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            iconCell.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?.withSymbolConfiguration(iconConfig)
            iconCell.isBordered = false
            iconCell.highlightsBy = []
            iconCell.showsStateBy = []
            iconCell.imageScaling = .scaleProportionallyDown
            searchCell.searchButtonCell = iconCell
        }
        playlistSearchField = playlistSearch

        // Inline Create Playlist Bar
        inlineCreateContainer.translatesAutoresizingMaskIntoConstraints = false
        inlineCreateContainer.wantsLayer = true
        inlineCreateContainer.layer?.cornerRadius = 14
        inlineCreateContainer.layer?.borderWidth = 1.0
        inlineCreateContainer.layer?.shadowColor = NSColor.black.cgColor
        inlineCreateContainer.layer?.shadowOpacity = 0.22
        inlineCreateContainer.layer?.shadowRadius = 5
        inlineCreateContainer.layer?.shadowOffset = CGSize(width: 0, height: 1)
        inlineCreateContainer.isHidden = true

        inlineCreateTextField.translatesAutoresizingMaskIntoConstraints = false
        inlineCreateTextField.placeholderString = L("Enter playlist name...", "Название плейлиста...")
        inlineCreateTextField.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        inlineCreateTextField.isBordered = false
        inlineCreateTextField.drawsBackground = false
        inlineCreateTextField.focusRingType = .none
        inlineCreateTextField.target = self
        inlineCreateTextField.action = #selector(handleInlineCreateConfirm)

        let inlineConfirmBtn = ReactiveIconButton()
        inlineConfirmBtn.translatesAutoresizingMaskIntoConstraints = false
        let confirmConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        inlineConfirmBtn.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Create")?.withSymbolConfiguration(confirmConfig)
        inlineConfirmBtn.contentTintColor = NSColor(red: 0.18, green: 0.80, blue: 0.44, alpha: 1.0)
        inlineConfirmBtn.toolTip = L("Create (Return)", "Создать (Enter)")
        inlineConfirmBtn.target = self
        inlineConfirmBtn.action = #selector(handleInlineCreateConfirm)
        inlineConfirmBtn.widthAnchor.constraint(equalToConstant: 20).isActive = true
        inlineConfirmBtn.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let inlineCancelBtn = ReactiveIconButton()
        inlineCancelBtn.translatesAutoresizingMaskIntoConstraints = false
        let cancelConfig = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        inlineCancelBtn.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Cancel")?.withSymbolConfiguration(cancelConfig)
        inlineCancelBtn.contentTintColor = NSColor(white: 0.60, alpha: 1.0)
        inlineCancelBtn.toolTip = L("Cancel", "Отмена")
        inlineCancelBtn.target = self
        inlineCancelBtn.action = #selector(handleInlineCreateCancel)
        inlineCancelBtn.widthAnchor.constraint(equalToConstant: 18).isActive = true
        inlineCancelBtn.heightAnchor.constraint(equalToConstant: 18).isActive = true

        inlineCreateContainer.addSubview(inlineCreateTextField)
        inlineCreateContainer.addSubview(inlineConfirmBtn)
        inlineCreateContainer.addSubview(inlineCancelBtn)

        NSLayoutConstraint.activate([
            inlineCreateTextField.leadingAnchor.constraint(equalTo: inlineCreateContainer.leadingAnchor, constant: 6),
            inlineCreateTextField.centerYAnchor.constraint(equalTo: inlineCreateContainer.centerYAnchor),
            inlineCreateTextField.trailingAnchor.constraint(equalTo: inlineConfirmBtn.leadingAnchor, constant: -4),

            inlineConfirmBtn.trailingAnchor.constraint(equalTo: inlineCancelBtn.leadingAnchor, constant: -2),
            inlineConfirmBtn.centerYAnchor.constraint(equalTo: inlineCreateContainer.centerYAnchor),

            inlineCancelBtn.trailingAnchor.constraint(equalTo: inlineCreateContainer.trailingAnchor, constant: -4),
            inlineCancelBtn.centerYAnchor.constraint(equalTo: inlineCreateContainer.centerYAnchor)
        ])

        let createWidthAnchor = inlineCreateContainer.widthAnchor.constraint(equalToConstant: 0)
        createWidthAnchor.isActive = true
        playlistCreateWidthAnchor = createWidthAnchor

        // Dedicated Action Row with Search on Left and Context Actions on Right
        let dedicatedActionRow = NSView()
        dedicatedActionRow.translatesAutoresizingMaskIntoConstraints = false

        dedicatedActionRow.addSubview(playlistSearch)
        dedicatedActionRow.addSubview(inlineCreateContainer)
        dedicatedActionRow.addSubview(actionsTrailingStack)

        NSLayoutConstraint.activate([
            playlistSearch.leadingAnchor.constraint(equalTo: dedicatedActionRow.leadingAnchor, constant: 4),
            playlistSearch.centerYAnchor.constraint(equalTo: dedicatedActionRow.centerYAnchor),
            playlistSearch.trailingAnchor.constraint(equalTo: actionsTrailingStack.leadingAnchor, constant: -8),

            inlineCreateContainer.leadingAnchor.constraint(equalTo: dedicatedActionRow.leadingAnchor, constant: 4),
            inlineCreateContainer.trailingAnchor.constraint(equalTo: dedicatedActionRow.trailingAnchor),
            inlineCreateContainer.centerYAnchor.constraint(equalTo: dedicatedActionRow.centerYAnchor),

            actionsTrailingStack.trailingAnchor.constraint(equalTo: dedicatedActionRow.trailingAnchor),
            actionsTrailingStack.centerYAnchor.constraint(equalTo: dedicatedActionRow.centerYAnchor)
        ])

        let topControlsStack = NSStackView(views: [
            subHeaderStack,
            libraryNavContainer,
            dedicatedActionRow,
            librarySectionHeaderLabel
        ])
        topControlsStack.orientation = .vertical
        topControlsStack.spacing = 7
        topControlsStack.alignment = .leading
        topControlsStack.translatesAutoresizingMaskIntoConstraints = false

        // Vertical List in Scroll View
        playlistsStackView.orientation = .vertical
        playlistsStackView.alignment = .leading
        playlistsStackView.spacing = 5
        playlistsStackView.translatesAutoresizingMaskIntoConstraints = false

        let playlistScroll = NSScrollView()
        playlistScroll.translatesAutoresizingMaskIntoConstraints = false
        playlistScroll.hasVerticalScroller = false
        playlistScroll.drawsBackground = false
        playlistScroll.borderType = .noBorder

        let clipView = SettingsFlippedClipView()
        clipView.drawsBackground = false
        playlistScroll.contentView = clipView
        playlistScroll.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(handlePlaylistScrollBoundsDidChange(_:)), name: NSView.boundsDidChangeNotification, object: clipView)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSettingsPlaybackStateChanged(_:)), name: NSNotification.Name("Mooziac_PlaybackStateChanged"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSettingsDownloadProgress(_:)), name: DownloadManager.progressNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handlePlaylistsUpdated), name: NSNotification.Name("Mooziac_PlaylistsUpdated"), object: nil)

        let docView = SettingsFlippedDocView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(playlistsStackView)
        detailStackView.orientation = .vertical
        detailStackView.alignment = .leading
        detailStackView.spacing = 5
        detailStackView.translatesAutoresizingMaskIntoConstraints = false
        detailStackView.isHidden = true
        docView.addSubview(detailStackView)
        playlistScroll.documentView = docView
        playlistScrollView = playlistScroll

        let playlistsTopConstraint = playlistsStackView.topAnchor.constraint(equalTo: docView.topAnchor)
        let detailTopConstraint = detailStackView.topAnchor.constraint(equalTo: docView.topAnchor)
        playlistsStackTopConstraint = playlistsTopConstraint
        detailStackTopConstraint = detailTopConstraint
        let docHeightConstraint = docView.heightAnchor.constraint(equalToConstant: 100)
        playlistWindowHeightConstraint = docHeightConstraint
        NSLayoutConstraint.activate([
            playlistsTopConstraint,
            playlistsStackView.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            playlistsStackView.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            detailTopConstraint,
            detailStackView.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            detailStackView.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            docHeightConstraint,
            docView.widthAnchor.constraint(equalTo: playlistScroll.widthAnchor)
        ])

        subView.addSubview(topControlsStack)
        subView.addSubview(playlistScroll)

        NSLayoutConstraint.activate([
            topControlsStack.topAnchor.constraint(equalTo: subView.topAnchor, constant: 4),
            topControlsStack.leadingAnchor.constraint(equalTo: subView.leadingAnchor),
            topControlsStack.trailingAnchor.constraint(equalTo: subView.trailingAnchor),

            subHeaderStack.widthAnchor.constraint(equalTo: topControlsStack.widthAnchor),
            subHeaderStack.heightAnchor.constraint(equalToConstant: 24),

            libraryNavContainer.widthAnchor.constraint(equalTo: topControlsStack.widthAnchor),
            libraryNavContainer.heightAnchor.constraint(equalToConstant: 48),

            libraryNavStack.topAnchor.constraint(equalTo: libraryNavContainer.topAnchor),
            libraryNavStack.leadingAnchor.constraint(equalTo: libraryNavContainer.leadingAnchor),
            libraryNavStack.trailingAnchor.constraint(equalTo: libraryNavContainer.trailingAnchor),
            libraryNavStack.bottomAnchor.constraint(equalTo: libraryNavContainer.bottomAnchor),

            librarySectionHeaderLabel.widthAnchor.constraint(equalTo: topControlsStack.widthAnchor),
            librarySectionHeaderLabel.heightAnchor.constraint(equalToConstant: 12),

            dedicatedActionRow.widthAnchor.constraint(equalTo: topControlsStack.widthAnchor),
            dedicatedActionRow.heightAnchor.constraint(equalToConstant: 32),

            playlistSearch.heightAnchor.constraint(equalToConstant: 28),
            inlineCreateContainer.heightAnchor.constraint(equalToConstant: 28),

            playlistScroll.topAnchor.constraint(equalTo: topControlsStack.bottomAnchor, constant: 8),
            playlistScroll.leadingAnchor.constraint(equalTo: subView.leadingAnchor),
            playlistScroll.trailingAnchor.constraint(equalTo: subView.trailingAnchor),
            playlistScroll.bottomAnchor.constraint(equalTo: subView.bottomAnchor, constant: -4)
        ])

        settingsContainerView.addSubview(mainStack)
        settingsContainerView.addSubview(subView)
        setupGestureMappingSubView()
        setupSearchResultsPanel()

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: settingsContainerView.topAnchor, constant: 4),
            mainStack.leadingAnchor.constraint(equalTo: settingsContainerView.leadingAnchor, constant: 12),
            mainStack.trailingAnchor.constraint(equalTo: settingsContainerView.trailingAnchor, constant: -12),
            mainStack.bottomAnchor.constraint(equalTo: settingsContainerView.bottomAnchor, constant: -4),

            subView.topAnchor.constraint(equalTo: settingsContainerView.topAnchor, constant: 4),
            subView.leadingAnchor.constraint(equalTo: settingsContainerView.leadingAnchor, constant: 4),
            subView.trailingAnchor.constraint(equalTo: settingsContainerView.trailingAnchor, constant: -4),
            subView.bottomAnchor.constraint(equalTo: settingsContainerView.bottomAnchor, constant: -4),

            featuresHeaderRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            featuresStack.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            utilityContainer.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            utilityContainer.heightAnchor.constraint(equalToConstant: 16),

            themeRow.widthAnchor.constraint(equalTo: featuresStack.widthAnchor),
            progressRow.widthAnchor.constraint(equalTo: featuresStack.widthAnchor),
            audioQualityRow.widthAnchor.constraint(equalTo: featuresStack.widthAnchor),
            loudnessRow.widthAnchor.constraint(equalTo: featuresStack.widthAnchor),
            gesturesRow.widthAnchor.constraint(equalTo: featuresStack.widthAnchor),
            lyricsRow.widthAnchor.constraint(equalTo: featuresStack.widthAnchor),
            discordRow.widthAnchor.constraint(equalTo: featuresStack.widthAnchor)
        ])

        showMainSettingsView()
        updateSettingsThemeHighlight()
        updateSettingsUpdateButtonStyle()
    }

    @objc private func handleClosePlaylistPanel() {
        collapseSettings()
    }

    @objc public func showMainSettingsView() {
        hideSearchResultsPanel()
        if let mainStack = settingsContainerView.subviews.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("MainSettingsStack") }) {
            mainStack.isHidden = false
        }
        if let subView = settingsContainerView.subviews.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("PlaylistSubView") }) {
            subView.isHidden = true
        }
        if let gestureSubView = settingsContainerView.subviews.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("GestureMappingSubView") }) {
            gestureSubView.isHidden = true
        }
        if let visualView = settingsContainerView.subviews.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("VisualStageSubView") }) {
            visualView.isHidden = true
        }
        settingsHeaderLabel.isHidden = false
        updateSettingsUpdateButtonStyle()
    }

    public func showAddToPlaylistSubView() {
        hideSearchResultsPanel()
        if let mainStack = settingsContainerView.subviews.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("MainSettingsStack") }) {
            mainStack.isHidden = true
        }
        if let subView = settingsContainerView.subviews.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("PlaylistSubView") }) {
            subView.isHidden = false
        }
        if let visualView = settingsContainerView.subviews.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("VisualStageSubView") }) {
            visualView.isHidden = true
        }
        settingsHeaderLabel.isHidden = true
        playlistDetailMode = nil
        playlistAddMode = false
        isPlaylistSearchActive = true
        isPlaylistCreateOpen = false
        resetPlaylistSectionChrome()
        applySearchCreateFieldState(animated: false)
        refreshPlaylistsSection()
        updateSettingsThemeHighlight()
    }

    private func findSettingsUpdateButton() -> SettingsLinkButton? {
        func search(in view: NSView) -> SettingsLinkButton? {
            if let btn = view as? SettingsLinkButton,
               btn.identifier == NSUserInterfaceItemIdentifier("SettingsUpdateButton") {
                return btn
            }
            for sub in view.subviews {
                if let found = search(in: sub) {
                    return found
                }
            }
            return nil
        }
        return search(in: settingsContainerView)
    }

    private func updateSettingsUpdateButtonStyle() {
        guard let updateButton = findSettingsUpdateButton() else { return }
        let tone = currentSettingsTone()
        updateButton.normalColor = tone.secondaryText.withAlphaComponent(0.6)
        updateButton.hoverColor = tone.primaryText
    }

    @objc func handleCheckForUpdatesTapped() {
        UpdateManager.shared.checkForUpdates(userInitiated: true)
    }

    @objc func handleLanguageToggleTapped() {
        guard let button = settingsLanguageButton else {
            LocalizationManager.shared.toggleLanguage()
            return
        }
        let menu = NSMenu(title: L("Language / Язык"))
        let current = LocalizationManager.shared.currentLanguage
        for lang in AppLanguage.allCases {
            let item = NSMenuItem(
                title: "\(lang.displayName) (\(lang.shortCode))",
                action: #selector(handleSelectLanguageFromSettingsMenu(_:)),
                keyEquivalent: ""
            )
            item.representedObject = lang.rawValue
            item.state = (lang == current) ? .on : .off
            item.target = self
            menu.addItem(item)
        }
        let selectedItem = menu.items.first(where: { $0.state == .on })
        menu.popUp(positioning: selectedItem, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc func handleSelectLanguageFromSettingsMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = AppLanguage(rawValue: raw) else { return }
        LocalizationManager.shared.currentLanguage = lang
        AnalyticsManager.shared.trackLanguageChange(lang, source: "settings_panel")
        let toast = "✓ \(L("Language", "Язык")): \(lang.displayName)"
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: toast)
    }

    func refreshSettingsLocalization() {
        let currentLang = LocalizationManager.shared.currentLanguage
        settingsHeaderLabel.stringValue = L("SETTINGS & OPTIONS", "НАСТРОЙКИ И ОПЦИИ")
        featuresSectionLabel.stringValue = L("PLAYER PREFERENCES", "НАСТРОЙКИ ПЛЕЕРА")
        playlistSectionLabel.stringValue = L("PLAYLISTS", "ПЛЕЙЛИСТЫ")
        settingsLanguageButton?.title = "🌐 \(currentLang.shortCode)"
        settingsLanguageButton?.toolTip = "\(L("Switch Language", "Выбрать язык")) (\(currentLang.displayName))"
        settingsRateButton?.title = L("Alexey Egelskiy", "Алексей Егельский")
        settingsRateButton?.toolTip = L("Developer: Alexey Egelskiy", "Разработчик: Алексей Егельский")
        settingsSupportButton?.title = L("About", "О приложении")
        settingsSupportButton?.toolTip = L("About Organum & License", "Об Organum и лицензии")
        if let updateButton = findSettingsUpdateButton() {
            updateButton.title = "↻ \(L("Updates", "Обновления"))"
            updateButton.toolTip = L("Check for Updates…", "Проверить обновления…")
            updateSettingsUpdateButtonStyle()
        }

        let localizedTitles = [
            L("Player Themes", "Тема плеера"),
            L("Timeline Track", "Полоса прогресса"),
            L("Audio Quality", "Качество звука"),
            L("Loudness Leveling", "Выравнивание громкости"),
            L("Edge Gestures", "Жесты по краям"),
            L("Live Lyric Flow", "Бегущий текст песни"),
            L("Discord Status", "Статус в Discord")
        ]
        for (idx, lbl) in featureTitleLabels.enumerated() where idx < localizedTitles.count {
            lbl.stringValue = localizedTitles[idx]
        }

        let localizedDescs = [
            currentThemeDisplayName(),
            ProgressStyle.current.displayName,
            currentAudioQualityDisplayName(),
            L("Consistent volume across tracks", "Стабильная громкость между треками"),
            L("Edge swipes and trackpad taps", "Свайпы по краям и жесты трекпада"),
            L("Realtime synchronized lyric bar", "Синхронизированный текст в меню-баре"),
            L("Broadcast live track on Discord", "Показывать текущий трек в Discord")
        ]
        for (idx, lbl) in featureDescLabels.enumerated() where idx < localizedDescs.count {
            lbl.stringValue = localizedDescs[idx]
        }

        historyPlayAllButton.toolTip = L("Play All History", "Воспроизвести всю историю")
        historyShuffleButton.toolTip = L("Shuffle History", "Перемешать историю")
        upNextSaveButton.toolTip = L("Save Queue as Playlist", "Сохранить очередь как плейлист")
        upNextRadioButton.toolTip = L("Keep Playing Similar Songs (Autoplay Radio)", "Похожие треки (авторадио)")
        playlistDetailBackButton.toolTip = L("Back to playlists", "Назад к плейлистам")
        playlistDetailPlayAllButton.toolTip = L("Play All", "Воспроизвести всё")
        playlistDetailShuffleButton.toolTip = L("Shuffle", "Перемешать")
        playlistDetailDownloadAllButton.toolTip = L("Download All Tracks", "Скачать все треки")
        playlistDetailCreateButton.toolTip = L("Create New Playlist", "Создать плейлист")
        playlistDetailDeleteButton.toolTip = L("Delete Playlist", "Удалить плейлист")
        playlistDetailAddButton.toolTip = L("Add Currently Playing Song", "Добавить текущий трек")
        playlistDetailRenameButton.toolTip = L("Rename Playlist", "Переименовать плейлист")
        playlistImportButton.toolTip = L("Import Playlist or Local Folder", "Импортировать плейлист или папку")
        playlistDetailExportButton.toolTip = L("Export Playlist (.m3u8, .json)", "Экспорт плейлиста (.m3u8, .json)")
        playlistSearchToggleButton.toolTip = L("Search Playlists", "Поиск плейлистов")
        playlistBulkDeleteButton.toolTip = L("Delete Selected Playlists", "Удалить выбранные плейлисты")
        playlistSelectionDoneButton.title = L("Done", "Готово")
        playlistSelectionDoneButton.toolTip = L("Exit Selection Mode", "Выйти из режима выбора")
        playlistSearchField?.placeholderString = L("Search your library…", "Поиск в библиотеке…")
        inlineCreateTextField.placeholderString = L("Enter playlist name...", "Название плейлиста...")
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
    }

    @objc func handleRateMooziacTapped() {
        handleSupportTapped()
    }

    @objc func handleSupportTapped() {
        let alert = NSAlert()
        alert.messageText = "Organum v\(UpdateManager.shared.currentVersion)"
        alert.informativeText = L(
            """
            Developer: Alexey Egelskiy

            Desktop YouTube Music & offline player for macOS (based on MIT-licensed open-source Mooziac, Copyright © 2026 ThreeTen).
            """,
            """
            Разработчик: Алексей Егельский

            Десктопный плеер YouTube Music и офлайн-медиатека для macOS (на базе open-source проекта под лицензией MIT).
            """
        )
        alert.alertStyle = .informational
        alert.addButton(withTitle: L("OK", "ОК"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
