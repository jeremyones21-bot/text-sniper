import Cocoa
import Carbon
import Vision
import CoreGraphics
import ServiceManagement
import ScreenCaptureKit

// MARK: - Global hotkey (Carbon RegisterEventHotKey)

final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onFire: () -> Void

    init(keyCode: UInt32, modifiers: UInt32, onFire: @escaping () -> Void) {
        self.onFire = onFire

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData else { return noErr }
            let me = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { me.onFire() }
            return noErr
        }, 1, &spec, selfPtr, &handler)

        let hotKeyID = EventHotKeyID(signature: OSType(0x54585350 /* 'TXSP' */), id: 1)
        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

// MARK: - Selection overlay

final class SelectionView: NSView {
    var onComplete: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: NSPoint?
    private var currentRect: NSRect = .zero

    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        // Dim the whole screen.
        NSColor(white: 0, alpha: 0.28).setFill()
        bounds.fill()

        guard currentRect.width > 0, currentRect.height > 0 else { return }

        // Punch a clear hole for the selection.
        NSColor.clear.set()
        let hole = currentRect
        NSGraphicsContext.current?.compositingOperation = .copy
        NSColor(white: 0, alpha: 0.0).setFill()
        hole.fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver

        // Border around the selection.
        let border = NSBezierPath(rect: currentRect)
        border.lineWidth = 1.5
        NSColor.controlAccentColor.setStroke()
        border.stroke()

        // Dimensions label.
        let w = Int(currentRect.width.rounded())
        let h = Int(currentRect.height.rounded())
        let text = "\(w) × \(h)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let pad: CGFloat = 5
        var labelOrigin = NSPoint(x: currentRect.minX, y: currentRect.maxY + 4)
        if labelOrigin.y + size.height + pad * 2 > bounds.maxY {
            labelOrigin.y = currentRect.minY - size.height - pad * 2 - 4
        }
        let labelRect = NSRect(x: labelOrigin.x, y: labelOrigin.y,
                               width: size.width + pad * 2, height: size.height + pad * 2)
        NSColor(white: 0, alpha: 0.75).setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: NSPoint(x: labelRect.minX + pad, y: labelRect.minY + pad),
                                withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentRect = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = startPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        currentRect = NSRect(x: min(start.x, p.x), y: min(start.y, p.y),
                             width: abs(p.x - start.x), height: abs(p.y - start.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { startPoint = nil }
        let rect = currentRect
        currentRect = .zero
        needsDisplay = true
        if rect.width < 3 || rect.height < 3 {
            onCancel?()
            return
        }
        // Convert view-local -> window -> screen (Cocoa, bottom-left origin).
        let inWindow = convert(rect, to: nil)
        let onScreen = window?.convertToScreen(inWindow) ?? inWindow
        onComplete?(onScreen)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } // Esc
        else { super.keyDown(with: event) }
    }
}

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class SelectionController {
    private var windows: [OverlayWindow] = []
    private var completion: ((CGRect?) -> Void)?

    func begin(completion: @escaping (CGRect?) -> Void) {
        guard windows.isEmpty else { return }
        self.completion = completion

        NSApp.activate(ignoringOtherApps: true)

        for screen in NSScreen.screens {
            let win = OverlayWindow(contentRect: screen.frame, styleMask: .borderless,
                                    backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.level = .screenSaver
            win.backgroundColor = .clear
            win.isOpaque = false
            win.hasShadow = false
            win.ignoresMouseEvents = false
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            win.setFrame(screen.frame, display: true)

            let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onComplete = { [weak self] rect in self?.finish(rect) }
            view.onCancel = { [weak self] in self?.finish(nil) }
            win.contentView = view
            win.makeKeyAndOrderFront(nil)
            windows.append(win)
        }
        NSCursor.crosshair.set()
    }

    private func finish(_ rect: CGRect?) {
        let done = completion
        completion = nil
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        done?(rect)
    }
}

// MARK: - Capture + OCR

enum Capture {
    /// Screenshot a Cocoa-global (bottom-left origin) rect via ScreenCaptureKit.
    static func image(cocoaRect: CGRect, completion: @escaping (CGImage?) -> Void) {
        // Which display holds the selection?
        let center = NSPoint(x: cocoaRect.midX, y: cocoaRect.midY)
        let nsScreen = NSScreen.screens.first { NSPointInRect(center, $0.frame) }
            ?? NSScreen.main
        guard let nsScreen,
              let num = nsScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { completion(nil); return }
        let displayID = CGDirectDisplayID(num.uint32Value)
        let scale = nsScreen.backingScaleFactor

        // Rect within that display, top-left origin, in points.
        let local = CGRect(x: cocoaRect.minX - nsScreen.frame.minX,
                           y: nsScreen.frame.maxY - cocoaRect.maxY,
                           width: cocoaRect.width, height: cocoaRect.height)

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: false)
                guard let display = content.displays.first(where: { $0.displayID == displayID })
                        ?? content.displays.first else {
                    await MainActor.run { completion(nil) }; return
                }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.sourceRect = local
                config.width = Int((local.width * scale).rounded())
                config.height = Int((local.height * scale).rounded())
                config.showsCursor = false
                config.scalesToFit = false
                let cg = try await SCScreenshotManager.captureImage(
                    contentFilter: filter, configuration: config)
                await MainActor.run { completion(cg) }
            } catch {
                NSLog("Capture failed: \(error)")
                await MainActor.run { completion(nil) }
            }
        }
    }

    static func recognizeText(in image: CGImage, keepLineBreaks: Bool,
                              completion: @escaping (String?) -> Void) {
        let request = VNRecognizeTextRequest { req, _ in
            guard let results = req.results as? [VNRecognizedTextObservation] else {
                completion(nil); return
            }
            // Sort top-to-bottom, then left-to-right (Vision uses bottom-left normalized coords).
            let sorted = results.sorted { a, b in
                if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.01 {
                    return a.boundingBox.midY > b.boundingBox.midY
                }
                return a.boundingBox.minX < b.boundingBox.minX
            }
            let lines = sorted.compactMap { $0.topCandidates(1).first?.string }
            let joined = keepLineBreaks ? lines.joined(separator: "\n") : lines.joined(separator: " ")
            completion(joined.isEmpty ? nil : joined)
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        DispatchQueue.global(qos: .userInitiated).async {
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try? handler.perform([request])
        }
    }
}

// MARK: - Transient HUD feedback

enum HUD {
    static func show(_ message: String, success: Bool) {
        guard let screen = NSScreen.main else { return }
        let panel = NSPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .transient]

        let container = NSVisualEffectView()
        container.material = .hudWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.masksToBounds = true

        let symbol = NSImageView(image: NSImage(
            systemSymbolName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
            accessibilityDescription: nil) ?? NSImage())
        symbol.contentTintColor = success ? .systemGreen : .systemOrange
        symbol.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(symbol)
        container.addSubview(label)
        NSLayoutConstraint.activate([
            symbol.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            symbol.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            symbol.widthAnchor.constraint(equalToConstant: 22),
            symbol.heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])

        let width = label.intrinsicContentSize.width + 22 + 10 + 18 + 18
        let size = NSSize(width: width, height: 48)
        panel.setContentSize(size)
        panel.contentView = container
        let x = screen.frame.midX - size.width / 2
        let y = screen.frame.minY + screen.frame.height * 0.18
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                panel.animator().alphaValue = 0
            }, completionHandler: { panel.orderOut(nil) })
        }
    }
}

// MARK: - Settings

final class SettingsWindowController: NSWindowController {
    private let keepLineBreaksBox = NSButton(checkboxWithTitle: "Keep line breaks", target: nil, action: nil)
    private let soundBox = NSButton(checkboxWithTitle: "Play sound on capture", target: nil, action: nil)
    private let launchBox = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let permissionLabel = NSTextField(labelWithString: "")

    convenience init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 340),
                              styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "Text Sniper"
        window.isReleasedWhenClosed = false
        self.init(window: window)
        buildUI()
        window.center()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let icon = NSImageView(image: NSImage(systemSymbolName: "text.viewfinder",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 40, weight: .regular)
        icon.contentTintColor = .controlAccentColor

        let title = NSTextField(labelWithString: "Text Sniper")
        title.font = .systemFont(ofSize: 22, weight: .bold)

        let subtitle = NSTextField(wrappingLabelWithString:
            "Press  ⌘⇧2  anywhere to grab text off your screen.\nDrag over any text and it’s copied to your clipboard.")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor

        keepLineBreaksBox.target = self
        keepLineBreaksBox.action = #selector(toggleKeepLineBreaks)
        keepLineBreaksBox.state = Prefs.keepLineBreaks ? .on : .off

        soundBox.target = self
        soundBox.action = #selector(toggleSound)
        soundBox.state = Prefs.playSound ? .on : .off

        launchBox.target = self
        launchBox.action = #selector(toggleLaunchAtLogin)
        launchBox.state = Prefs.launchAtLoginEnabled ? .on : .off

        permissionLabel.font = .systemFont(ofSize: 12)
        permissionLabel.maximumNumberOfLines = 2
        permissionLabel.lineBreakMode = .byWordWrapping
        refreshPermissionLabel()

        let permBtn = NSButton(title: "Open Screen Recording Settings…",
                               target: self, action: #selector(openScreenRecordingSettings))
        permBtn.bezelStyle = .rounded

        let quitBtn = NSButton(title: "Quit Text Sniper", target: NSApp,
                               action: #selector(NSApplication.terminate(_:)))
        quitBtn.bezelStyle = .rounded

        let checks = NSStackView(views: [keepLineBreaksBox, soundBox, launchBox])
        checks.orientation = .vertical
        checks.alignment = .leading
        checks.spacing = 8

        let permStack = NSStackView(views: [permissionLabel, permBtn])
        permStack.orientation = .vertical
        permStack.alignment = .leading
        permStack.spacing = 6

        let stack = NSStackView(views: [icon, title, subtitle, separator(),
                                        checks, separator(), permStack, separator(), quitBtn])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 24, right: 28)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 364).isActive = true
        return box
    }

    func refreshPermissionLabel() {
        let granted = CGPreflightScreenCaptureAccess()
        permissionLabel.stringValue = granted
            ? "✓ Screen Recording permission granted."
            : "⚠︎ Screen Recording permission is required to read text.\nEnable Text Sniper, then relaunch it."
        permissionLabel.textColor = granted ? .systemGreen : .systemOrange
    }

    @objc private func toggleKeepLineBreaks() { Prefs.keepLineBreaks = keepLineBreaksBox.state == .on }
    @objc private func toggleSound() { Prefs.playSound = soundBox.state == .on }

    @objc private func toggleLaunchAtLogin() {
        Prefs.setLaunchAtLogin(launchBox.state == .on)
        launchBox.state = Prefs.launchAtLoginEnabled ? .on : .off
    }

    @objc private func openScreenRecordingSettings() {
        CGRequestScreenCaptureAccess()
        if let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func present() {
        refreshPermissionLabel()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Preferences

enum Prefs {
    private static let d = UserDefaults.standard
    static var keepLineBreaks: Bool {
        get { d.object(forKey: "keepLineBreaks") as? Bool ?? true }
        set { d.set(newValue, forKey: "keepLineBreaks") }
    }
    static var playSound: Bool {
        get { d.object(forKey: "playSound") as? Bool ?? true }
        set { d.set(newValue, forKey: "playSound") }
    }
    static var hasLaunchedBefore: Bool {
        get { d.bool(forKey: "hasLaunchedBefore") }
        set { d.set(newValue, forKey: "hasLaunchedBefore") }
    }
    static var launchAtLoginEnabled: Bool {
        if #available(macOS 13.0, *) { return SMAppService.mainApp.status == .enabled }
        return false
    }
    static func setLaunchAtLogin(_ enabled: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { NSLog("Launch-at-login toggle failed: \(error)") }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let showSettingsNotification =
        Notification.Name("com.jeremyjones.textsniper.showSettings")

    private var hotKey: HotKey?
    private let selection = SelectionController()
    private var settings: SettingsWindowController?
    private var busy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.jeremyjones.textsniper"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }

        if !others.isEmpty {
            // A primary instance is already running (e.g. relaunched via Spotlight):
            // tell it to open Settings, then quietly exit so we stay single-instance.
            DistributedNotificationCenter.default().postNotificationName(
                Self.showSettingsNotification, object: nil, userInfo: nil, deliverImmediately: true)
            exit(0)
        }

        // We are the primary instance.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(showSettings),
            name: Self.showSettingsNotification, object: nil)

        // ⌘⇧2  ->  keyCode 19 = kVK_ANSI_2
        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_2),
                        modifiers: UInt32(cmdKey | shiftKey)) { [weak self] in
            self?.startCapture()
        }

        // First-ever launch: show Settings so the user can grant permission & see it's alive.
        // Afterwards it just runs silently in the background.
        if !Prefs.hasLaunchedBefore {
            Prefs.hasLaunchedBefore = true
            showSettings()
        }
    }

    // Reopening via Finder while already running (rare with LSUIElement) -> show Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    @objc private func showSettings() {
        if settings == nil { settings = SettingsWindowController() }
        settings?.present()
    }

    private func startCapture() {
        guard !busy else { return }
        busy = true
        selection.begin { [weak self] rect in
            guard let self else { return }
            guard let rect else { self.busy = false; return } // cancelled
            // Small delay so the overlay is fully gone before the screenshot is taken.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                Capture.image(cocoaRect: rect) { image in
                    guard let image else {
                        self.busy = false
                        HUD.show("Couldn’t capture — check Screen Recording permission", success: false)
                        self.settings?.refreshPermissionLabel()
                        return
                    }
                    Capture.recognizeText(in: image, keepLineBreaks: Prefs.keepLineBreaks) { text in
                        DispatchQueue.main.async {
                            self.busy = false
                            guard let text else { HUD.show("No text found", success: false); return }
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(text, forType: .string)
                            if Prefs.playSound { NSSound(named: "Pop")?.play() }
                            let n = text.count
                            HUD.show("Copied \(n) character\(n == 1 ? "" : "s")", success: true)
                        }
                    }
                }
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
