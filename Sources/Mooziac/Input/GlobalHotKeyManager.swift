import AppKit
import Carbon
import ApplicationServices

public final class GlobalHotKeyManager {
    public static let shared = GlobalHotKeyManager()
    
    public static let didChangeStateNotification = Notification.Name("GlobalHotKeyManagerDidChangeState")
    public static let accessibilityStateDidChangeNotification = Notification.Name("GlobalHotKeyManagerAccessibilityDidChange")

    struct MediaKeyActions {
        var toggleMusicPlayPause: () -> Void
        var musicNextTrack: () -> Void
        var musicPreviousTrack: () -> Void
        var musicStartHoldSeek: (Bool) -> Void
        var musicStopHoldSeek: () -> Void
        var videoTogglePlayPause: () -> Void
        var videoSeekBy: (Double) -> Void

        static let live = MediaKeyActions(
            toggleMusicPlayPause: { NowPlayingManager.shared.togglePlayPause() },
            musicNextTrack: { NowPlayingManager.shared.nextTrack() },
            musicPreviousTrack: { NowPlayingManager.shared.previousTrack() },
            musicStartHoldSeek: { forward in NowPlayingManager.shared.startHoldSeek(forward: forward) },
            musicStopHoldSeek: { NowPlayingManager.shared.stopHoldSeek() },
            videoTogglePlayPause: { VideoPlayerCoordinator.shared.togglePlayPause() },
            videoSeekBy: { seconds in VideoPlayerCoordinator.shared.seekBy(seconds: seconds) }
        )
    }
    
    private var eventMonitor: Any?
    private var localMonitor: Any?
    private var localKeyUpMonitor: Any?
    private var localSystemMonitor: Any?
    private var mediaKeyEventTap: CFMachPort?
    private var mediaKeyRunLoopSource: CFRunLoopSource?
    private var accessibilityPollTimer: Timer?
    private var accessibilityRetryTimer: Timer?
    private var accessibilityRetryCount: Int = 0
    private var didBecomeActiveObserver: NSObjectProtocol?
    private var hotKeyRefs: [EventHotKeyRef?] = []
    public private(set) var lastHardwareMediaKeyTimestamp: TimeInterval = 0
    private var eventHandler: EventHandlerRef?
    private var activeCarbonHoldTimer: Timer?
    private var activeCarbonHotKeyID: UInt32?
    private var didTriggerCarbonHoldSeek: Bool = false
    private var activeLocalSeekKeyCode: UInt16?
    private var didTriggerLocalHoldSeek: Bool = false
    public static let mediaKeyHoldThreshold: TimeInterval = 0.34
    public static let mediaKeyRepeatMinHold: TimeInterval = 0.24
    private var activeMediaKeyHoldTimer: Timer?
    private var activeMediaKeyCode: Int?
    private var activeMediaKeyDownTime: TimeInterval = 0
    private var didTriggerMediaKeyHoldSeek: Bool = false
    
    public var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "YTM_globalShortcutsEnabled") as? Bool ?? true }
        set {
            guard isEnabled != newValue else { return }
            UserDefaults.standard.set(newValue, forKey: "YTM_globalShortcutsEnabled")
            if newValue {
                startMonitoring()
            } else {
                stopMonitoring()
            }
            NotificationCenter.default.post(name: GlobalHotKeyManager.didChangeStateNotification, object: nil)
        }
    }
    
    private init() {}
    
    public func startMonitoring() {
        guard isEnabled else { return }
        registerCarbonHotKeys()
        registerNSEventMonitors()
        registerHardwareMediaKeyMonitor()
    }
    
    private func registerCarbonHotKeys() {
        guard eventHandler == nil else { return }
        
        let eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let status = InstallEventHandler(GetApplicationEventTarget(), { (_, event, _) -> OSStatus in
            guard let event = event else { return noErr }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamName(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard err == noErr, hotKeyID.signature == OSType(0x4D4F4F5A) else { return noErr } // 'MOOZ'
            let kind = GetEventKind(event)
            
            DispatchQueue.main.async {
                if GestureMappingManager.shared.isYouTubeMode {
                    guard kind == UInt32(kEventHotKeyPressed) else { return }
                    switch hotKeyID.id {
                    case 1: // Play / Pause
                        VideoPlayerCoordinator.shared.togglePlayPause()
                    case 2: // Next Track -> Seek +10s
                        VideoPlayerCoordinator.shared.seekBy(seconds: 10)
                    case 3: // Previous Track -> Seek -10s
                        VideoPlayerCoordinator.shared.seekBy(seconds: -10)
                    default:
                        break
                    }
                    return
                }

                if kind == UInt32(kEventHotKeyPressed) {
                    switch hotKeyID.id {
                    case 1: // Play / Pause
                        NowPlayingManager.shared.togglePlayPause()
                    case 2, 3: // Tap = Next/Previous track, Hold (>=0.32s) = Seek forward/backward
                        GlobalHotKeyManager.shared.beginCarbonHoldSeekOrSkip(id: hotKeyID.id)
                    case 4: // Like Track
                        NowPlayingManager.shared.toggleLike()
                    case 5: // Toggle Tray Window (Ctrl+Opt+M / Cmd+Shift+M)
                        StatusItemManager.shared?.toggleFromShortcut()
                    default:
                        break
                    }
                } else if kind == UInt32(kEventHotKeyReleased), hotKeyID.id == 2 || hotKeyID.id == 3 {
                    GlobalHotKeyManager.shared.endCarbonHoldSeekOrSkip(id: hotKeyID.id)
                }
            }
            return noErr
        }, eventTypes.count, eventTypes, nil, &eventHandler)
        
        guard status == noErr else { return }
        
        // Register Carbon Hotkeys (Zero-overhead OS-level interrupt triggers):
        // Safe Control+Option shortcuts only (avoid Cmd+Shift conflicts like Cmd+Shift+M / Cmd+Shift+Arrows / Cmd+Shift+L).
        let shortcuts = Self.registeredCarbonShortcutModifiers

        for (code, flags, id) in shortcuts {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(code, flags, EventHotKeyID(signature: OSType(0x4D4F4F5A), id: id), GetApplicationEventTarget(), 0, &ref)
            if let ref = ref {
                hotKeyRefs.append(ref)
            }
        }
    }
    
    public static let registeredCarbonShortcutModifiers: [(UInt32, UInt32, UInt32)] = [
        (49, UInt32(controlKey | optionKey), 1),
        (124, UInt32(controlKey | optionKey), 2),
        (123, UInt32(controlKey | optionKey), 3),
        (37, UInt32(controlKey | optionKey), 4),
        (46, UInt32(controlKey | optionKey), 5)
    ]

    private func beginCarbonHoldSeekOrSkip(id: UInt32) {
        activeCarbonHoldTimer?.invalidate()
        activeCarbonHotKeyID = id
        didTriggerCarbonHoldSeek = false
        let timer = Timer(timeInterval: 0.32, repeats: false) { [weak self] _ in
            guard let self = self, self.activeCarbonHotKeyID == id else { return }
            self.didTriggerCarbonHoldSeek = true
            NowPlayingManager.shared.startHoldSeek(forward: id == 2)
        }
        RunLoop.main.add(timer, forMode: .common)
        activeCarbonHoldTimer = timer
    }

    private func endCarbonHoldSeekOrSkip(id: UInt32) {
        guard activeCarbonHotKeyID == id else { return }
        activeCarbonHoldTimer?.invalidate()
        activeCarbonHoldTimer = nil
        activeCarbonHotKeyID = nil
        if didTriggerCarbonHoldSeek {
            didTriggerCarbonHoldSeek = false
            NowPlayingManager.shared.stopHoldSeek()
        } else {
            if id == 2 {
                NowPlayingManager.shared.nextTrack()
            } else {
                NowPlayingManager.shared.previousTrack()
            }
        }
    }

    private func registerNSEventMonitors() {
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if self?.handleKeyEvent(event) == true {
                    return nil
                }
                return event
            }
        }
        if localKeyUpMonitor == nil {
            localKeyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
                if self?.handleKeyUpEvent(event) == true {
                    return nil
                }
                return event
            }
        }
        
        Log.general.debug("Global shortcuts registered via native Carbon events")
    }

    private func handleKeyUpEvent(_ event: NSEvent) -> Bool {
        guard let pendingKey = activeLocalSeekKeyCode, event.keyCode == pendingKey else {
            return false
        }
        activeLocalSeekKeyCode = nil
        if didTriggerLocalHoldSeek {
            didTriggerLocalHoldSeek = false
        } else {
            DispatchQueue.main.async {
                if pendingKey == 124 {
                    NowPlayingManager.shared.nextTrack()
                } else {
                    NowPlayingManager.shared.previousTrack()
                }
            }
        }
        return true
    }
    
    @discardableResult
    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard isEnabled else { return false }
        let modifierFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isControlOption = modifierFlags.contains([.control, .option])

        guard isControlOption else { return false }
        
        if GestureMappingManager.shared.isYouTubeMode {
            switch event.keyCode {
            case 49: // Spacebar -> Play / Pause
                DispatchQueue.main.async {
                    VideoPlayerCoordinator.shared.togglePlayPause()
                }
                return true
            case 124: // Right Arrow -> Seek +10s
                DispatchQueue.main.async {
                    VideoPlayerCoordinator.shared.seekBy(seconds: 10)
                }
                return true
            case 123: // Left Arrow -> Seek -10s
                DispatchQueue.main.async {
                    VideoPlayerCoordinator.shared.seekBy(seconds: -10)
                }
                return true
            default:
                return false
            }
        }

        switch event.keyCode {
        case 49: // Spacebar -> Play / Pause
            if event.isARepeat { return true }
            DispatchQueue.main.async {
                NowPlayingManager.shared.togglePlayPause()
            }
            return true
        case 124: // Right Arrow -> Tap: Next Track, Hold: Seek Forward
            if event.isARepeat {
                didTriggerLocalHoldSeek = true
                DispatchQueue.main.async {
                    NowPlayingManager.shared.fastForward(seconds: 5.0)
                }
            } else {
                activeLocalSeekKeyCode = 124
                didTriggerLocalHoldSeek = false
            }
            return true
        case 123: // Left Arrow -> Tap: Previous Track, Hold: Rewind
            if event.isARepeat {
                didTriggerLocalHoldSeek = true
                DispatchQueue.main.async {
                    NowPlayingManager.shared.rewind(seconds: 5.0)
                }
            } else {
                activeLocalSeekKeyCode = 123
                didTriggerLocalHoldSeek = false
            }
            return true
        case 37: // 'L' key -> Like Track
            if event.isARepeat { return true }
            DispatchQueue.main.async {
                NowPlayingManager.shared.toggleLike()
            }
            return true
        case 46: // 'M' key -> Toggle Player Window
            if event.isARepeat { return true }
            DispatchQueue.main.async {
                StatusItemManager.shared?.toggleFromShortcut()
            }
            return true
        default:
            return false
        }
    }
    
    public var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    public func shouldSuppressRemoteCommand(within window: TimeInterval = 0.35, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard isEnabled, mediaKeyEventTap != nil || isAccessibilityGranted else {
            return false
        }
        return (now - lastHardwareMediaKeyTimestamp) < window
    }

    public func requestAccessibilityAccess() {
        NSApp.activate(ignoringOtherApps: true)
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        if trusted {
            stopAccessibilityTimers()
            registerHardwareMediaKeyMonitor()
            NotificationCenter.default.post(name: Self.accessibilityStateDidChangeNotification, object: nil)
            return
        }

        if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settingsURL)
        }

        accessibilityPollTimer?.invalidate()
        accessibilityRetryCount = 0
        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }
            self.accessibilityRetryCount += 1
            if AXIsProcessTrusted() {
                self.stopAccessibilityTimers()
                self.registerHardwareMediaKeyMonitor()
                NotificationCenter.default.post(name: Self.accessibilityStateDidChangeNotification, object: nil)
            } else if self.accessibilityRetryCount >= 60 {
                timer.invalidate()
                self.accessibilityPollTimer = nil
            }
        }
    }

    private func stopAccessibilityTimers() {
        accessibilityPollTimer?.invalidate()
        accessibilityPollTimer = nil
        accessibilityRetryTimer?.invalidate()
        accessibilityRetryTimer = nil
        accessibilityRetryCount = 0
    }

    private func schedulePassiveAccessibilityRetry() {
        if didBecomeActiveObserver == nil {
            didBecomeActiveObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self = self, self.isEnabled, self.mediaKeyEventTap == nil, AXIsProcessTrusted() else { return }
                self.stopAccessibilityTimers()
                self.registerHardwareMediaKeyMonitor()
                NotificationCenter.default.post(name: Self.accessibilityStateDidChangeNotification, object: nil)
            }
        }

        guard accessibilityRetryTimer == nil else { return }
        let retryTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] timer in
            guard let self = self, self.isEnabled else {
                timer.invalidate()
                self?.accessibilityRetryTimer = nil
                return
            }
            guard self.mediaKeyEventTap == nil else {
                self.stopAccessibilityTimers()
                return
            }
            if AXIsProcessTrusted() {
                self.stopAccessibilityTimers()
                self.registerHardwareMediaKeyMonitor()
                NotificationCenter.default.post(name: Self.accessibilityStateDidChangeNotification, object: nil)
            }
        }
        retryTimer.tolerance = 5.0
        accessibilityRetryTimer = retryTimer
    }

    private func registerHardwareMediaKeyMonitor() {
        if localSystemMonitor == nil {
            localSystemMonitor = NSEvent.addLocalMonitorForEvents(matching: .systemDefined) { [weak self] event in
                // Only intercept `.systemDefined` locally when the global `CGEventTap` is
                // attached and actually swallowing hardware keys before `rcd`. When
                // Accessibility is not granted yet (`mediaKeyEventTap == nil`), macOS `rcd`
                // already delivers media keys via `MPRemoteCommandCenter`; handling them
                // in `localSystemMonitor` as well causes a double-toggle (pause -> play).
                guard let self = self, self.mediaKeyEventTap != nil else {
                    return event
                }
                if self.handleSystemMediaEvent(event) {
                    return nil
                }
                return event
            }
        }
        guard mediaKeyEventTap == nil else { return }
        guard AXIsProcessTrusted() else {
            schedulePassiveAccessibilityRetry()
            return
        }
        let mask = CGEventMask(1 << 14) // NX_SYSDEFINED
        let callback: CGEventTapCallBack = { _, type, cgEvent, refcon in
            guard let refcon = refcon else { return Unmanaged.passUnretained(cgEvent) }
            let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = manager.mediaKeyEventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(cgEvent)
            }
            if let nsEvent = NSEvent(cgEvent: cgEvent), manager.handleSystemMediaEvent(nsEvent) {
                return nil
            }
            return Unmanaged.passUnretained(cgEvent)
        }
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        if let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: userInfo
        ) {
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            self.mediaKeyEventTap = tap
            self.mediaKeyRunLoopSource = source
            stopAccessibilityTimers()
        }
    }

    @discardableResult
    private func handleSystemMediaEvent(_ event: NSEvent) -> Bool {
        guard isEnabled,
              event.type == .systemDefined,
              event.subtype.rawValue == 8 else {
            return false
        }
        let data1 = event.data1
        let keyCode = Int((data1 & 0xFFFF0000) >> 16)
        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isRepeat = (keyFlags & 0x1) != 0
        let isYouTubeMode = (StatusItemManager.shared?.currentMode == .youtube) || GestureMappingManager.shared.isYouTubeMode

        return processMediaKey(
            keyCode: keyCode,
            keyState: keyState,
            isRepeat: isRepeat,
            isYouTubeMode: isYouTubeMode
        )
    }

    /// Processes a macOS `NX_SYSDEFINED` media key event (keyDown = `0x0A`, keyUp = `0x0B`).
    /// Swallows the full keyDown/keyUp lifecycle for supported media keys (`16...20`) so
    /// macOS `rcd` never forwards Play/Skip/Seek events to Apple Music.
    @discardableResult
    func processMediaKey(
        keyCode: Int,
        keyState: Int,
        isRepeat: Bool,
        isYouTubeMode: Bool,
        now: TimeInterval = CACurrentMediaTime(),
        actions: MediaKeyActions = .live
    ) -> Bool {
        guard isEnabled else { return false }

        // 16 = NX_KEYTYPE_PLAY, 17 = NX_KEYTYPE_NEXT, 18 = NX_KEYTYPE_PREVIOUS,
        // 19 = NX_KEYTYPE_FAST (MacBook F9 ⏩), 20 = NX_KEYTYPE_REWIND (MacBook F7 ⏪)
        guard (16...20).contains(keyCode) else {
            return false
        }

        let isDown = (keyState == 0x0A)
        let isUp = (keyState == 0x0B)
        guard isDown || isUp else {
            return true
        }
        if isDown && !isRepeat {
            lastHardwareMediaKeyTimestamp = Date().timeIntervalSince1970
        }

        let perform = { [weak self] in
            guard let self = self else { return }

            if keyCode == 16 {
                if isDown && !isRepeat {
                    if isYouTubeMode {
                        actions.videoTogglePlayPause()
                    } else {
                        actions.toggleMusicPlayPause()
                    }
                }
                return
            }

            // Unified tap-vs-hold state machine for all four skip/seek keys:
            // F9/Next (19, 17) and F7/Previous (20, 18).
            // Short tap -> Next/Previous track; Hold (>= 0.34s or repeat >= 0.24s) -> Continuous hold-seek.
            let forward = (keyCode == 17 || keyCode == 19)
            if isYouTubeMode {
                if isDown {
                    self.activeMediaKeyCode = keyCode
                    actions.videoSeekBy(forward ? 10.0 : -10.0)
                } else if isUp && self.activeMediaKeyCode == keyCode {
                    self.activeMediaKeyCode = nil
                }
                return
            }

            if isDown {
                if isRepeat {
                    if self.activeMediaKeyCode == keyCode,
                       !self.didTriggerMediaKeyHoldSeek,
                       (now - self.activeMediaKeyDownTime) >= Self.mediaKeyRepeatMinHold {
                        self.activeMediaKeyHoldTimer?.invalidate()
                        self.activeMediaKeyHoldTimer = nil
                        self.didTriggerMediaKeyHoldSeek = true
                        actions.musicStartHoldSeek(forward)
                    }
                    return
                }
                self.activeMediaKeyHoldTimer?.invalidate()
                self.activeMediaKeyCode = keyCode
                self.activeMediaKeyDownTime = now
                self.didTriggerMediaKeyHoldSeek = false
                let timer = Timer(timeInterval: Self.mediaKeyHoldThreshold, repeats: false) { [weak self] _ in
                    guard let self = self,
                          self.activeMediaKeyCode == keyCode,
                          !self.didTriggerMediaKeyHoldSeek else { return }
                    self.didTriggerMediaKeyHoldSeek = true
                    actions.musicStartHoldSeek(forward)
                }
                RunLoop.main.add(timer, forMode: .common)
                self.activeMediaKeyHoldTimer = timer
            } else if isUp, self.activeMediaKeyCode == keyCode {
                self.activeMediaKeyHoldTimer?.invalidate()
                self.activeMediaKeyHoldTimer = nil
                self.activeMediaKeyCode = nil
                self.activeMediaKeyDownTime = 0
                if self.didTriggerMediaKeyHoldSeek {
                    self.didTriggerMediaKeyHoldSeek = false
                    actions.musicStopHoldSeek()
                } else if forward {
                    actions.musicNextTrack()
                } else {
                    actions.musicPreviousTrack()
                }
            }
        }

        if Thread.isMainThread {
            perform()
        } else {
            DispatchQueue.main.async(execute: perform)
        }
        return true
    }

    public func stopMonitoring() {
        stopAccessibilityTimers()
        if let observer = didBecomeActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            didBecomeActiveObserver = nil
        }
        activeCarbonHoldTimer?.invalidate()
        activeCarbonHoldTimer = nil
        activeCarbonHotKeyID = nil
        didTriggerCarbonHoldSeek = false
        activeLocalSeekKeyCode = nil
        didTriggerLocalHoldSeek = false
        activeMediaKeyHoldTimer?.invalidate()
        activeMediaKeyHoldTimer = nil
        activeMediaKeyCode = nil
        activeMediaKeyDownTime = 0
        didTriggerMediaKeyHoldSeek = false
        if let monitor = localSystemMonitor {
            NSEvent.removeMonitor(monitor)
            localSystemMonitor = nil
        }
        if let source = mediaKeyRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            mediaKeyRunLoopSource = nil
        }
        if let tap = mediaKeyEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            mediaKeyEventTap = nil
        }
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if let local = localMonitor {
            NSEvent.removeMonitor(local)
            localMonitor = nil
        }
        if let localUp = localKeyUpMonitor {
            NSEvent.removeMonitor(localUp)
            localKeyUpMonitor = nil
        }
        for ref in hotKeyRefs {
            if let ref = ref {
                UnregisterEventHotKey(ref)
            }
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
    }
}
