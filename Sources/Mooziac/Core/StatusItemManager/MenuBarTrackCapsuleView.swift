import AppKit
import QuartzCore

/// Compact, hit-test-transparent track capsule rendered directly inside the menu bar
/// status item (`[artwork] Title — Artist [equalizer]`).
final class MenuBarTrackCapsuleView: NSView {
    private let artworkView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let eqHostView = NSView()
    private var eqBarLayers: [CALayer] = []
    private var eqTimer: Timer?
    private var eqPhase: Int = 0
    private var isPlayingState: Bool = false

    public private(set) var preferredWidth: CGFloat = 120.0

    private static let minWidth: CGFloat = 76.0
    private static let maxWidth: CGFloat = 136.0
    private static let capsuleHeight: CGFloat = 20.0
    private static let horizontalPadding: CGFloat = 4.5
    private static let artworkSize: CGFloat = 14.0
    private static let spacing: CGFloat = 4.0
    private static let eqWidth: CGFloat = 12.0
    private static let eqHeight: CGFloat = 12.0

    private static let organumGold = NSColor(red: 222.0 / 255.0, green: 184.0 / 255.0, blue: 99.0 / 255.0, alpha: 1.0)
    private static let barPatterns: [[CGFloat]] = [
        [0.42, 0.92, 0.56, 0.78],
        [0.84, 0.45, 0.96, 0.40],
        [0.52, 0.76, 0.38, 0.92],
        [0.95, 0.58, 0.80, 0.48],
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopAnimations()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Always pass clicks & scrolls straight through to NSStatusBarButton
        return nil
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = Self.capsuleHeight / 2.0
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5

        artworkView.wantsLayer = true
        artworkView.layer?.cornerRadius = 3.5
        artworkView.layer?.cornerCurve = .continuous
        artworkView.layer?.masksToBounds = true
        artworkView.imageScaling = .scaleAxesIndependently
        artworkView.image = Self.fallbackArtworkImage()

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.isBezeled = false
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.drawsBackground = false

        eqHostView.wantsLayer = true
        let barW: CGFloat = 2.0
        let barGap: CGFloat = 1.2
        for i in 0..<4 {
            let bar = CALayer()
            bar.cornerRadius = 1.0
            bar.backgroundColor = Self.organumGold.cgColor
            let x = CGFloat(i) * (barW + barGap)
            bar.frame = CGRect(x: x, y: 2, width: barW, height: 3)
            eqHostView.layer?.addSublayer(bar)
            eqBarLayers.append(bar)
        }

        addSubview(artworkView)
        addSubview(titleLabel)
        addSubview(eqHostView)

        applyAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.72).cgColor
            layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
            titleLabel.textColor = NSColor(white: 0.96, alpha: 1.0)
        } else {
            layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.10).cgColor
            layer?.borderColor = NSColor(white: 0.0, alpha: 0.12).cgColor
            titleLabel.textColor = NSColor(white: 0.08, alpha: 0.92)
        }
        let barColor = isPlayingState
            ? Self.organumGold.cgColor
            : (isDark ? NSColor(white: 1.0, alpha: 0.42).cgColor : NSColor(white: 0.1, alpha: 0.45).cgColor)
        for bar in eqBarLayers {
            bar.backgroundColor = barColor
        }
    }

    public static func formattedTrackText(title: String, artist: String, includeArtist: Bool = false) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard includeArtist, !cleanArtist.isEmpty else { return cleanTitle }
        return "\(cleanTitle) — \(cleanArtist)"
    }

    public func update(title: String, artist: String, isPlaying: Bool, artwork: NSImage?) {
        let displayText = Self.formattedTrackText(title: title, artist: artist, includeArtist: false)
        if titleLabel.stringValue != displayText {
            titleLabel.stringValue = displayText
        }
        let resolvedArt = artwork ?? Self.fallbackArtworkImage()
        if artworkView.image !== resolvedArt {
            artworkView.image = resolvedArt
        }

        let playingChanged = (isPlayingState != isPlaying)
        isPlayingState = isPlaying
        if playingChanged {
            applyAppearanceColors()
        }

        if isPlaying {
            startAnimationsIfNeeded()
        } else {
            stopAnimations()
            layoutEqBars(heights: [0.25, 0.25, 0.25, 0.25], animated: false)
        }

        let textWidth = ceil((displayText as NSString).size(withAttributes: [.font: titleLabel.font ?? NSFont.systemFont(ofSize: 11.5, weight: .medium)]).width)
        let idealWidth = Self.horizontalPadding * 2
            + Self.artworkSize
            + Self.spacing
            + textWidth
            + Self.spacing
            + Self.eqWidth
            + 2.0
        preferredWidth = min(Self.maxWidth, max(Self.minWidth, idealWidth))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height > 0 ? bounds.height : Self.capsuleHeight
        let w = bounds.width > 0 ? bounds.width : preferredWidth

        let artY = round((h - Self.artworkSize) / 2.0)
        artworkView.frame = NSRect(x: Self.horizontalPadding, y: artY, width: Self.artworkSize, height: Self.artworkSize)

        let eqX = max(Self.horizontalPadding + Self.artworkSize + Self.spacing, w - Self.horizontalPadding - Self.eqWidth)
        let eqY = round((h - Self.eqHeight) / 2.0)
        eqHostView.frame = NSRect(x: eqX, y: eqY, width: Self.eqWidth, height: Self.eqHeight)

        let textX = artworkView.frame.maxX + Self.spacing
        let textW = max(20.0, eqX - Self.spacing - textX)
        let textH: CGFloat = 15.0
        let textY = round((h - textH) / 2.0) + 0.5
        titleLabel.frame = NSRect(x: textX, y: textY, width: textW, height: textH)
    }

    private func startAnimationsIfNeeded() {
        guard eqTimer == nil else { return }
        let timer = Timer(timeInterval: 0.32, repeats: true) { [weak self] _ in
            guard let self, self.isPlayingState else { return }
            self.eqPhase = (self.eqPhase + 1) % Self.barPatterns.count
            self.layoutEqBars(heights: Self.barPatterns[self.eqPhase], animated: false)
        }
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        eqTimer = timer
        layoutEqBars(heights: Self.barPatterns[eqPhase], animated: false)
    }

    public func stopAnimations() {
        eqTimer?.invalidate()
        eqTimer = nil
    }

    public func animateTapFeedback() {
        guard let layer else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.55
        pulse.toValue = 1.0
        pulse.duration = 0.16
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(pulse, forKey: "tapPulse")
    }

    private func layoutEqBars(heights: [CGFloat], animated: Bool) {
        let maxBarH = Self.eqHeight - 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.12)
        for (idx, bar) in eqBarLayers.enumerated() {
            let ratio = idx < heights.count ? heights[idx] : 0.4
            let h = max(2.0, round(maxBarH * ratio))
            var f = bar.frame
            f.origin.y = round((Self.eqHeight - h) / 2.0)
            f.size.height = h
            bar.frame = f
        }
        CATransaction.commit()
    }

    private static func fallbackArtworkImage() -> NSImage {
        return AppArtworkHelper.defaultArtwork
    }
}
