import AppKit

extension DynamicIslandPlayerView {
    func currentThemeDisplayName() -> String {
        switch PlayerDesign.current {
        case .adaptive: return L("Live dynamic artwork backdrop", "Живой динамический фон обложки")
        case .darkMode: return L("Deep pitch-black dark contrast", "Глубокий тёмный OLED-контраст")
        case .glassMode: return L("Translucent frosted glass panel", "Полупрозрачное матовое стекло")
        case .liquidFluid: return L("Watery pure transparent liquid glass", "Лёгкое прозрачное жидкое стекло")
        }
    }

    func currentAudioQualityDisplayName() -> String {
        let base = MusicAudioQuality.current.shortName
        let state = NowPlayingManager.shared.currentState
        if NowPlayingManager.shared.engineMode == .online,
           state.isPlaying,
           !state.currentAudioQuality.isEmpty,
           (state.currentAudioQuality.contains("kbps") || state.currentAudioQuality.contains("itag")) {
            let shortStream = state.currentAudioQuality
                .replacingOccurrences(of: " (High Quality)", with: "")
                .replacingOccurrences(of: " (Standard Quality)", with: "")
                .replacingOccurrences(of: " (Low Quality)", with: "")
            return "\(base) · \(shortStream)"
        }
        return MusicAudioQuality.current.displayName
    }

    private func makeStepFeatureRow(
        icon: String,
        title: String,
        description: String,
        toggle: NativeCapsuleStepToggleView,
        totalSteps: Int,
        currentStep: Int,
        onStep: @escaping (Int) -> Void
    ) -> (row: NSView, descLabel: NSTextField) {
        let row = NSView()
        row.wantsLayer = true
        row.layer?.cornerRadius = 8
        row.translatesAutoresizingMaskIntoConstraints = false

        let iconImg = NSImageView()
        iconImg.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        if let img = NSImage(systemSymbolName: icon, accessibilityDescription: title)?.withSymbolConfiguration(config) {
            iconImg.image = img
        }
        iconImg.widthAnchor.constraint(equalToConstant: 16).isActive = true
        iconImg.heightAnchor.constraint(equalToConstant: 16).isActive = true

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLbl.isEditable = false
        titleLbl.isSelectable = false
        titleLbl.refusesFirstResponder = true

        let descLbl = NSTextField(labelWithString: description)
        descLbl.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        descLbl.isEditable = false
        descLbl.isSelectable = false
        descLbl.refusesFirstResponder = true

        featureIconViews.append(iconImg)
        featureTitleLabels.append(titleLbl)
        featureDescLabels.append(descLbl)
        featureRowContainers.append(row)

        let textStack = NSStackView(views: [titleLbl, descLbl])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.setContentCompressionResistancePriority(.required, for: .vertical)
        descLbl.setContentCompressionResistancePriority(.required, for: .vertical)

        toggle.totalSteps = totalSteps
        toggle.stepIndex = currentStep
        toggle.onStep = onStep
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.widthAnchor.constraint(equalToConstant: 32).isActive = true
        toggle.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let rowStack = NSStackView(views: [iconImg, textStack, toggle])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 8
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(rowStack)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 35),
            rowStack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 6),
            rowStack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -6),
            rowStack.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textStack.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
        ])
        rowStack.setHuggingPriority(.init(251), for: .horizontal)
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        return (row, descLbl)
    }

    func makeThemeFeatureRow() -> NSView {
        let currentThemeStep: Int
        switch PlayerDesign.current {
        case .adaptive: currentThemeStep = 0
        case .darkMode: currentThemeStep = 1
        case .glassMode: currentThemeStep = 2
        case .liquidFluid: currentThemeStep = 3
        }
        let built = makeStepFeatureRow(
            icon: "paintbrush.fill",
            title: L("Player Themes", "Тема плеера"),
            description: currentThemeDisplayName(),
            toggle: themeToggle,
            totalSteps: 4,
            currentStep: currentThemeStep
        ) { [weak self] step in
            switch step {
            case 0:
                PlayerDesign.current = .adaptive
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Theme: Adaptive", "Тема: Адаптивная"))
            case 1:
                PlayerDesign.current = .darkMode
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Theme: OLED Dark", "Тема: OLED Тёмная"))
            case 2:
                PlayerDesign.current = .glassMode
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Theme: Crystal Glass", "Тема: Матовое стекло"))
            case 3:
                PlayerDesign.current = .liquidFluid
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Theme: Watery Transparent", "Тема: Жидкое стекло"))
            default:
                break
            }
            self?.applyTheme()
            self?.themeDescLabel?.stringValue = self?.currentThemeDisplayName() ?? ""
            self?.updateSettingsThemeHighlight()
            AnalyticsManager.shared.trackThemeChange(PlayerDesign.current)
        }
        self.themeDescLabel = built.descLabel
        return built.row
    }

    @objc func themeCycleTapped() {
        switch PlayerDesign.current {
        case .adaptive:
            PlayerDesign.current = .darkMode
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Theme: OLED Dark", "Тема: OLED Тёмная"))
        case .darkMode:
            PlayerDesign.current = .glassMode
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Theme: Crystal Glass", "Тема: Матовое стекло"))
        case .glassMode:
            PlayerDesign.current = .liquidFluid
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Theme: Watery Transparent", "Тема: Жидкое стекло"))
        case .liquidFluid:
            PlayerDesign.current = .adaptive
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: L("Theme: Adaptive", "Тема: Адаптивная"))
        }
        applyTheme()
        themeDescLabel?.stringValue = currentThemeDisplayName()
        updateSettingsThemeHighlight()
        AnalyticsManager.shared.trackThemeChange(PlayerDesign.current)
    }

    func makeProgressStyleFeatureRow() -> NSView {
        let allStyles = ProgressStyle.allCases
        let currentProgressStep = allStyles.firstIndex(of: ProgressStyle.current) ?? 0
        let built = makeStepFeatureRow(
            icon: "waveform.path.ecg",
            title: L("Timeline Track", "Полоса прогресса"),
            description: ProgressStyle.current.displayName,
            toggle: progressToggle,
            totalSteps: allStyles.count,
            currentStep: currentProgressStep
        ) { [weak self] step in
            guard step >= 0 && step < allStyles.count else { return }
            let next = allStyles[step]
            ProgressStyle.current = next
            self?.progressDescLabel?.stringValue = next.displayName
            self?.waveformProgressView.needsDisplay = true
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "\(L("Progress Bar", "Прогресс")): \(next.displayName)")
            AnalyticsManager.shared.trackProgressStyleChange(next)
        }
        self.progressDescLabel = built.descLabel
        return built.row
    }

    func makeAudioQualityFeatureRow() -> NSView {
        let allQualities = MusicAudioQuality.allCases
        let currentStep = allQualities.firstIndex(of: MusicAudioQuality.current) ?? 0
        let built = makeStepFeatureRow(
            icon: "hifispeaker.fill",
            title: L("Audio Quality", "Качество звука"),
            description: currentAudioQualityDisplayName(),
            toggle: audioQualityToggle,
            totalSteps: allQualities.count,
            currentStep: currentStep
        ) { [weak self] step in
            guard step >= 0 && step < allQualities.count else { return }
            let next = allQualities[step]
            MusicAudioQuality.current = next
            self?.audioQualityDescLabel?.stringValue = self?.currentAudioQualityDisplayName() ?? next.displayName
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "\(L("Audio", "Звук")): \(next.shortName)")
            AnalyticsManager.shared.trackAudioQualityChange(next)
        }
        self.audioQualityDescLabel = built.descLabel
        return built.row
    }

    @objc func progressStyleCycleTapped() {
        let all = ProgressStyle.allCases
        let current = ProgressStyle.current
        guard let idx = all.firstIndex(of: current) else { return }
        let next = all[(idx + 1) % all.count]
        ProgressStyle.current = next
        progressDescLabel?.stringValue = next.displayName
        waveformProgressView.needsDisplay = true
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "\(L("Progress Bar", "Прогресс")): \(next.displayName)")
        AnalyticsManager.shared.trackProgressStyleChange(next)
    }

    func makeFeatureRow(icon: String, title: String, description: String, isOn: Bool, toggle: NativeCapsuleToggleView, onToggle: @escaping (Bool) -> Void) -> NSView {
        let row = NSView()
        row.wantsLayer = true
        row.layer?.cornerRadius = 8
        row.translatesAutoresizingMaskIntoConstraints = false

        let iconImg = NSImageView()
        iconImg.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        if let img = NSImage(systemSymbolName: icon, accessibilityDescription: title)?.withSymbolConfiguration(config) {
            iconImg.image = img
        }
        iconImg.widthAnchor.constraint(equalToConstant: 16).isActive = true
        iconImg.heightAnchor.constraint(equalToConstant: 16).isActive = true

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLbl.isEditable = false
        titleLbl.isSelectable = false
        titleLbl.refusesFirstResponder = true

        let descLbl = NSTextField(labelWithString: description)
        descLbl.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        descLbl.isEditable = false
        descLbl.isSelectable = false
        descLbl.refusesFirstResponder = true

        featureIconViews.append(iconImg)
        featureTitleLabels.append(titleLbl)
        featureDescLabels.append(descLbl)
        featureRowContainers.append(row)

        let textStack = NSStackView(views: [titleLbl, descLbl])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.setContentCompressionResistancePriority(.required, for: .vertical)
        descLbl.setContentCompressionResistancePriority(.required, for: .vertical)

        toggle.isOn = isOn
        toggle.onToggle = onToggle
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.widthAnchor.constraint(equalToConstant: 32).isActive = true
        toggle.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let rowStack = NSStackView(views: [iconImg, textStack, toggle])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 8
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(rowStack)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 35),
            rowStack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 6),
            rowStack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -6),
            rowStack.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textStack.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
        ])
        rowStack.setHuggingPriority(.init(251), for: .horizontal)
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        return row
    }

    func makeNavigationButton(icon: String, title: String, description: String, action: Selector) -> NSView {
        let row = NSView()
        row.wantsLayer = true
        row.layer?.cornerRadius = 8
        row.translatesAutoresizingMaskIntoConstraints = false

        let iconImg = NSImageView()
        iconImg.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        if let img = NSImage(systemSymbolName: icon, accessibilityDescription: title)?.withSymbolConfiguration(config) {
            iconImg.image = img
        }
        iconImg.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        iconImg.widthAnchor.constraint(equalToConstant: 16).isActive = true
        iconImg.heightAnchor.constraint(equalToConstant: 16).isActive = true

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLbl.textColor = NSColor(white: 0.92, alpha: 1.0)
        titleLbl.isEditable = false
        titleLbl.isSelectable = false
        titleLbl.refusesFirstResponder = true

        let descLbl = NSTextField(labelWithString: description)
        descLbl.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        descLbl.textColor = NSColor(white: 0.6, alpha: 1.0)
        descLbl.isEditable = false
        descLbl.isSelectable = false
        descLbl.refusesFirstResponder = true

        featureIconViews.append(iconImg)
        featureTitleLabels.append(titleLbl)
        featureDescLabels.append(descLbl)

        let textStack = NSStackView(views: [titleLbl, descLbl])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.setContentCompressionResistancePriority(.required, for: .vertical)
        descLbl.setContentCompressionResistancePriority(.required, for: .vertical)

        let chevronImg = NSImageView()
        chevronImg.translatesAutoresizingMaskIntoConstraints = false
        let chevronConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevronImg.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next")?.withSymbolConfiguration(chevronConfig)
        chevronImg.contentTintColor = NSColor(white: 0.5, alpha: 1.0)
        chevronImg.widthAnchor.constraint(equalToConstant: 12).isActive = true
        chevronImg.heightAnchor.constraint(equalToConstant: 12).isActive = true
        featureChevronViews.append(chevronImg)

        let rowStack = NSStackView(views: [iconImg, textStack, chevronImg])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 8
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(rowStack)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 35),
            rowStack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 6),
            rowStack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -6),
            rowStack.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textStack.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
        ])
        rowStack.setHuggingPriority(.init(251), for: .horizontal)
        chevronImg.setContentHuggingPriority(.required, for: .horizontal)
        chevronImg.setContentCompressionResistancePriority(.required, for: .horizontal)

        let clickGesture = NSClickGestureRecognizer(target: self, action: action)
        row.addGestureRecognizer(clickGesture)
        return row
    }


    func currentSettingsTone() -> SettingsTone {
        switch PlayerDesign.current {
        case .darkMode, .adaptive:
            return .dark
        case .glassMode:
            return .light
        case .liquidFluid:
            return SystemAppearanceHelper.isDarkSystemAppearance ? .dark : .light
        }
    }

    func updateSettingsThemeHighlight() {
        let tone = currentSettingsTone()
        settingsHeaderLabel.textColor = tone.primaryText
        playlistSectionLabel.textColor = tone.primaryText
        featuresSectionLabel.textColor = tone.secondaryText
        settingsDivider.layer?.backgroundColor = tone.dividerColor.cgColor

        themeDescLabel?.stringValue = currentThemeDisplayName()
        progressDescLabel?.stringValue = ProgressStyle.current.displayName
        audioQualityDescLabel?.stringValue = currentAudioQualityDisplayName()

        themeToggle.updateVisuals()
        progressToggle.updateVisuals()
        audioQualityToggle.updateVisuals()
        masterGesturesToggle.isOn = EdgeVolumeEngine.shared.isEnabled
        masterGesturesToggle.updateVisuals()
        loudnessToggle.isOn = AppVolumeManager.shared.isLoudnessNormalizationEnabled
        loudnessToggle.updateVisuals()
        lyricsToggle.isOn = CenteredMenuBarLyricsWindowController.shared.isEnabled
        lyricsToggle.updateVisuals()
        discordToggle.isOn = DiscordRPCManager.shared.isEnabled
        discordToggle.updateVisuals()

        let currentThemeStep: Int
        switch PlayerDesign.current {
        case .adaptive: currentThemeStep = 0
        case .darkMode: currentThemeStep = 1
        case .glassMode: currentThemeStep = 2
        case .liquidFluid: currentThemeStep = 3
        }
        themeToggle.stepIndex = currentThemeStep
        let allStyles = ProgressStyle.allCases
        progressToggle.stepIndex = allStyles.firstIndex(of: ProgressStyle.current) ?? 0
        let allQualities = MusicAudioQuality.allCases
        audioQualityToggle.stepIndex = allQualities.firstIndex(of: MusicAudioQuality.current) ?? 0

        let isGlass = (PlayerDesign.current == .glassMode || (PlayerDesign.current == .liquidFluid && !SystemAppearanceHelper.isDarkSystemAppearance))
        for row in featureRowContainers {
            if isGlass {
                row.layer?.backgroundColor = NSColor(white: 0.0, alpha: 0.03).cgColor
                row.layer?.borderColor = NSColor(white: 0.0, alpha: 0.06).cgColor
                row.layer?.borderWidth = 0.5
            } else {
                row.layer?.backgroundColor = NSColor.clear.cgColor
                row.layer?.borderWidth = 0
            }
        }

        for icon in featureIconViews {
            icon.contentTintColor = tone.iconColor
        }
        for title in featureTitleLabels {
            title.textColor = tone.primaryText
        }
        for desc in featureDescLabels {
            desc.textColor = tone.secondaryText
        }
        for chevron in featureChevronViews {
            chevron.contentTintColor = tone.secondaryText.withAlphaComponent(0.7)
        }
        gestureMappingSectionLabel?.textColor = tone.primaryText

        let utilityMuted = tone.secondaryText.withAlphaComponent(0.6)
        settingsVersionLabel?.textColor = utilityMuted
        settingsRateButton?.normalColor = utilityMuted
        settingsRateButton?.hoverColor = tone.primaryText
        settingsSupportButton?.normalColor = utilityMuted
        settingsSupportButton?.hoverColor = tone.primaryText

        playlistSearchField?.applyPlaylistContainerStyle(tone: tone)
        playlistSearchField?.layer?.shadowOpacity = (tone == .light) ? 0.04 : 0.22

        librarySectionHeaderLabel.textColor = tone.secondaryText

        libraryNavContainer.layer?.borderWidth = 0
        libraryNavContainer.layer?.backgroundColor = NSColor.clear.cgColor

        let isDark = (PlayerDesign.current == .darkMode || tone == .dark)
        let cyan: NSColor
        if isGlass {
            cyan = NSColor.lightThemeSelector
        } else if isDark {
            cyan = NSColor.darkThemeSelector
        } else {
            cyan = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        }
        for btn in libraryNavButtons {
            btn.refresh(tone: tone, isGlass: isGlass, cyan: cyan)
        }
        settingsLanguageButton?.normalColor = cyan
        settingsLanguageButton?.hoverColor = tone.primaryText
        playlistDetailCreateButton.contentTintColor = isPlaylistCreateOpen ? cyan : tone.iconColor
        playlistImportButton.contentTintColor = tone.iconColor
        playlistDetailExportButton.contentTintColor = cyan

        downloadsPlayAllButton.contentTintColor = cyan
        downloadsShuffleButton.contentTintColor = cyan

        likedPlayAllButton.contentTintColor = cyan
        likedShuffleButton.contentTintColor = cyan

        historyPlayAllButton.contentTintColor = cyan
        historyShuffleButton.contentTintColor = cyan

        upNextSaveButton.contentTintColor = cyan
        upNextRadioButton.contentTintColor = cyan

        playlistDetailBackButton.contentTintColor = cyan
        playlistDetailPlayAllButton.contentTintColor = cyan
        playlistDetailShuffleButton.contentTintColor = cyan
        playlistDetailDownloadAllButton.contentTintColor = cyan
        playlistDetailRenameButton.contentTintColor = cyan
        playlistDetailAddButton.contentTintColor = cyan

        playlistSearchToggleButton.contentTintColor = isPlaylistSearchActive ? cyan : tone.iconColor
        playlistBulkDeleteButton.contentTintColor = NSColor(red: 0.95, green: 0.35, blue: 0.35, alpha: 1.0)
        playlistSelectionDoneButton.contentTintColor = cyan
        playlistSelectionDoneButton.layer?.borderColor = cyan.withAlphaComponent(0.35).cgColor
        playlistSelectionDoneButton.layer?.backgroundColor = cyan.withAlphaComponent(isGlass ? 0.08 : 0.14).cgColor

        inlineCreateTextField.textColor = tone.primaryText
        inlineCreateContainer.layer?.borderColor = tone.dividerColor.cgColor
        inlineCreateContainer.layer?.backgroundColor = (tone == .light ? NSColor(white: 0.0, alpha: 0.04) : NSColor(white: 1.0, alpha: 0.06)).cgColor

        gestureMappingSectionLabel?.textColor = tone.primaryText
        gestureMappingBackButton?.contentTintColor = cyan
        for rowView in gestureMappingRows {
            rowView.updateAppearance(tone: tone)
        }
    }
}

