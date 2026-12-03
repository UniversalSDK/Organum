import AppKit

protocol HeaderViewDelegate: AnyObject {
    func headerViewDidTapBack()
    func headerViewDidTapForward()
    func headerViewDidTapReload()
    func headerViewDidTapHome()
    func headerViewDidTapAccount()
    func headerViewDidTapPlayerOnly()
}

class HeaderView: NSView {
    weak var delegate: HeaderViewDelegate?
    
    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let reloadButton = NSButton()
    private let homeButton = NSButton()
    private let accountButton = NSButton()
    private let playerOnlyButton = NSButton()
    private let bottomDivider = NSView()
    private let trayAnchorIndicator = NSView()
    private var trayAnchorLeadingConstraint: NSLayoutConstraint?
    private let titleLabel = NSTextField(labelWithString: "Organum")
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        NotificationCenter.default.addObserver(self, selector: #selector(networkStatusChanged(_:)), name: NetworkMonitor.statusChangedNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: LocalizationManager.didChangeNotification, object: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        
        setupIconButton(backButton, systemName: "chevron.left", toolTip: L("Back"), action: #selector(backTapped))
        setupIconButton(forwardButton, systemName: "chevron.right", toolTip: L("Forward"), action: #selector(forwardTapped))
        setupIconButton(reloadButton, systemName: "arrow.clockwise", toolTip: L("Reload"), action: #selector(reloadTapped))
        setupIconButton(homeButton, systemName: "house", toolTip: L("Organum Home"), action: #selector(homeTapped))
        setupIconButton(accountButton, systemName: "person.circle", toolTip: L("Sign In / Switch Account"), action: #selector(accountTapped))
        setupIconButton(playerOnlyButton, systemName: "rectangle.compress.vertical", toolTip: L("Switch to Mini Player"), action: #selector(playerOnlyTapped))
        
        let subtleTint = NSColor(white: 0.90, alpha: 0.85)
        [backButton, forwardButton, reloadButton, homeButton, accountButton, playerOnlyButton].forEach {
            $0.contentTintColor = subtleTint
        }
        
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = NSColor(red: 0.96, green: 0.84, blue: 0.48, alpha: 0.92)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        trayAnchorIndicator.wantsLayer = true
        trayAnchorIndicator.layer?.backgroundColor = NSColor(red: 0.95, green: 0.82, blue: 0.42, alpha: 0.72).cgColor
        trayAnchorIndicator.layer?.cornerRadius = 1.5
        trayAnchorIndicator.translatesAutoresizingMaskIntoConstraints = false
        
        let leftStack = NSStackView(views: [backButton, forwardButton, reloadButton, homeButton, accountButton])
        leftStack.orientation = .horizontal
        leftStack.spacing = 6
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        
        bottomDivider.wantsLayer = true
        bottomDivider.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.06).cgColor
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false
        
        addSubview(trayAnchorIndicator)
        addSubview(leftStack)
        addSubview(titleLabel)
        addSubview(playerOnlyButton)
        addSubview(bottomDivider)
        
        let anchorLeading = trayAnchorIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 460)
        self.trayAnchorLeadingConstraint = anchorLeading
        let titleCenterX = titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor)
        titleCenterX.priority = .defaultHigh

        NSLayoutConstraint.activate([
            trayAnchorIndicator.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            trayAnchorIndicator.widthAnchor.constraint(equalToConstant: 44),
            trayAnchorIndicator.heightAnchor.constraint(equalToConstant: 3),
            anchorLeading,

            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            
            titleCenterX,
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leftStack.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: playerOnlyButton.leadingAnchor, constant: -12),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            
            playerOnlyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            playerOnlyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            
            bottomDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomDivider.heightAnchor.constraint(equalToConstant: 0.5)
        ])
    }

    func updateTrayAnchorX(_ localX: CGFloat, panelWidth: CGFloat) {
        let clampedX = max(16, min(localX - 22, max(16, panelWidth - 60)))
        trayAnchorLeadingConstraint?.constant = clampedX
    }
    
    private func setupIconButton(_ button: NSButton, systemName: String, toolTip: String, action: Selector) {
        button.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        if let image = NSImage(systemSymbolName: systemName, accessibilityDescription: toolTip)?.withSymbolConfiguration(config) {
            button.image = image
        } else {
            button.title = toolTip
        }
        button.bezelStyle = .inline
        button.isBordered = false
        button.target = self
        button.action = action
        button.toolTip = toolTip
        
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 24)
        ])
    }
    
    @objc private func backTapped() { delegate?.headerViewDidTapBack() }
    @objc private func forwardTapped() { delegate?.headerViewDidTapForward() }
    @objc private func reloadTapped() { delegate?.headerViewDidTapReload() }
    @objc private func homeTapped() { delegate?.headerViewDidTapHome() }
    @objc private func accountTapped() { delegate?.headerViewDidTapAccount() }
    @objc private func playerOnlyTapped() { delegate?.headerViewDidTapPlayerOnly() }
    
    @objc private func languageChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.backButton.toolTip = L("Back")
            self.forwardButton.toolTip = L("Forward")
            self.reloadButton.toolTip = L("Reload")
            self.homeButton.toolTip = L("Organum Home")
            self.accountButton.toolTip = L("Sign In / Switch Account")
            self.playerOnlyButton.toolTip = L("Switch to Mini Player")
            let isReachable = NetworkMonitor.shared.isReachable
            self.titleLabel.stringValue = isReachable ? "Organum" : L("⚡ Organum (Offline)", "⚡ Organum (Офлайн)")
        }
    }

    @objc private func networkStatusChanged(_ note: Notification) {
        let isReachable = note.userInfo?["isReachable"] as? Bool ?? true
        DispatchQueue.main.async { [weak self] in
            if isReachable {
                self?.titleLabel.stringValue = "Organum"
                self?.titleLabel.textColor = NSColor(red: 0.96, green: 0.84, blue: 0.48, alpha: 0.92)
            } else {
                self?.titleLabel.stringValue = L("⚡ Organum (Offline)", "⚡ Organum (Офлайн)")
                self?.titleLabel.textColor = NSColor(red: 1.0, green: 0.60, blue: 0.30, alpha: 1.0)
            }
        }
    }
}
