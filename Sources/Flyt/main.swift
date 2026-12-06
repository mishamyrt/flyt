import AppKit
import Combine
import SwiftUI

private final class TimerPanel: NSPanel {
    private var fieldEditor: NSTextView? {
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "a",
           let editor = fieldEditor {
            editor.selectAll(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           let editor = fieldEditor {
            let field = (editor.delegate as? NSView) ?? editor.superview ?? editor
            if !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) {
                makeFirstResponder(nil)
            }
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        if fieldEditor != nil { makeFirstResponder(nil) }
        super.resignKey()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = TimerModel()
    private lazy var server = TimerServer(model: model)
    private var panel: NSPanel!
    private var statusItem: NSStatusItem?
    private var statusUpdates: AnyCancellable?
    private var themeUpdates: AnyCancellable?
    private var statusTick: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appItem = menu.addItem(withTitle: "Flyt", action: nil, keyEquivalent: "")
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Flyt", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = menu

        panel = TimerPanel(contentRect: NSRect(x: 0, y: 0, width: 388, height: 292),
                           styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(kind)?.isHidden = true
        }
        panel.acceptsMouseMovedEvents = true
        panel.title = "Flyt"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: TimerView(model: model, server: server, close: { [weak self] in
            self?.panel.close()
        }, resize: resizePanel))
        content.safeAreaRegions = []
        content.sizingOptions = []
        panel.contentView = content
        panel.setFrame(NSRect(x: 0, y: 0, width: 388, height: 292), display: false)
        panel.center()
        panel.setFrameAutosaveName("Flyt Timer")
        resizePanel(TimerView.fullSize)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.target = self
        statusItem?.button?.action = #selector(showTimer)
        statusUpdates = model.$session
            .combineLatest(model.$preferences.map(\.showColoredBreakIcon).removeDuplicates())
            .sink { [weak self] session, coloredBreak in
                self?.scheduleStatusUpdates(for: session, coloredBreak: coloredBreak)
            }
        themeUpdates = model.$preferences.map(\.theme).removeDuplicates().sink { theme in
            NSApp.appearance = switch theme {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
        if model.preferences.showWindowAtLaunch { showTimer() }
        if model.preferences.startTimerAtLaunch { model.toggle() }

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        server.stop()
        model.suspend()
    }

    private func scheduleStatusUpdates(for session: Session, coloredBreak: Bool) {
        statusTick?.invalidate()
        renderStatus(session, coloredBreak: coloredBreak)
        guard session.deadline != nil else { return }
        let remaining = session.remaining(at: Date())
        let fraction = remaining.truncatingRemainder(dividingBy: 1)
        let firstTick = Date().addingTimeInterval(fraction > 0 ? fraction : 1)
        let timer = Timer(fire: firstTick, interval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderStatus(session, coloredBreak: coloredBreak) }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTick = timer
    }

    private func renderStatus(_ session: Session, coloredBreak: Bool) {
        guard let button = statusItem?.button else { return }
        let time = session.timeText(at: Date())
        let isBreak = coloredBreak && session.phase == .rest
        let renderer = ImageRenderer(content: StatusBadge(time: time, isBreak: isBreak))
        renderer.scale = 2
        let image = renderer.nsImage
        image?.isTemplate = !isBreak
        button.image = image
        button.toolTip = session.phaseName
        button.setAccessibilityLabel("Flyt, \(session.phaseName), \(time)")
    }

    @objc private func woke() { model.refresh() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showTimer()
        return true
    }

    private func resizePanel(_ size: CGSize, animate: Bool = false) {
        let frame = panel.frame
        var origin = CGPoint(x: frame.minX, y: frame.maxY - size.height)
        if let screen = panel.screen?.visibleFrame {
            origin.x = max(screen.minX, min(origin.x, screen.maxX - size.width))
            origin.y = max(screen.minY, min(origin.y, screen.maxY - size.height))
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? 0.28 : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(CGRect(origin: origin, size: size), display: true)
        }
    }

    @objc private func showTimer() {
        panel.deminiaturize(nil)
        panel.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
