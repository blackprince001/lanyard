import AppKit
import Carbon.HIToolbox
import SwiftUI

final class NotchPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    // Keeps macOS from pushing the panel down below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
}

final class Host: NSHostingView<RootView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the window at the top of the screen and decides when hovering opens and closes it.
@MainActor
final class PanelController {
    private let model: AppModel
    private let panel: NotchPanel
    private var monitors: [Any] = []
    private var opening: DispatchWorkItem?
    private var closing: DispatchWorkItem?
    private var menuOpen = false
    private var wasInside = false
    private var openedByKey = false

    init(model: AppModel) {
        self.model = model
        panel = NotchPanel(contentRect: NSRect(origin: .zero, size: Layout.window),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        // On every desktop, but gone in full screen and Mission Control.
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenNone, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true
        let host = Host(rootView: RootView(model: model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        model.resized = { [weak self] in self?.panelResized() }
        panel.onKey = { [weak self] in self?.key($0) ?? false }

        place()
        panel.orderFrontRegardless()

        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuOpen = true }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuOpen = false; self?.pointerMoved() }
        }
        // The global monitor covers other apps' windows; the local one covers ours.
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved() } },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] event in
                // A drag that began in the panel keeps it open, so a slider can be pulled past its end.
                MainActor.assumeIsolated { self?.pointerMoved(dragging: event.type == .leftMouseDragged) }
                return event
            },
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                MainActor.assumeIsolated { if let self, self.isOpen { self.close() } }
            },
        ].compactMap { $0 }
    }

    private var isOpen: Bool { model.mode != .closed && model.mode != .alert }

    /// Prefers the screen with a notch, then the main one.
    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notch = CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
        } else {
            model.hasNotch = false
            model.notch = CGSize(width: 150, height: 24)
        }
        panel.setFrame(NSRect(x: screen.frame.midX - Layout.window.width / 2, y: screen.frame.maxY - Layout.window.height,
                              width: Layout.window.width, height: Layout.window.height), display: true)
    }

    private func contains(_ point: NSPoint) -> Bool {
        let size = Layout.size(model)
        let frame = panel.frame
        // One extra point on top, because the pointer rests on the very edge of the screen.
        if NSRect(x: frame.midX + Layout.shift(model) - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height + 1).contains(point) { return true }
        guard model.mode == .closed else { return false }
        // People will point at whatever hangs below, so the song badge and the tips count too.
        func below(_ top: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Bool {
            NSRect(x: frame.midX - width / 2, y: frame.maxY - size.height - top - height, width: width, height: height).contains(point)
        }
        let song = model.songHangs ? Layout.song : 0
        return model.songHangs && below(0, Layout.songWidth(model), song)
            || model.showTips && below(song, CGFloat(model.badges.count + (model.customs.isEmpty ? 0 : 1)) * 22, Layout.tip)
    }

    /// Pointing at the companion goes straight to your agents.
    private var isOnCompanion: Bool {
        let x = NSEvent.mouseLocation.x - panel.frame.midX - model.notch.width / 2
        return model.showCompanion && x >= 0 && NSEvent.mouseLocation.y > panel.frame.maxY - model.notch.height
    }

    private func pointerMoved(dragging: Bool = false) {
        if model.showCompanion {
            let gaze = AppModel.gaze(from: NSPoint(x: panel.frame.midX + model.notch.width / 2 + Layout.companion / 2, y: panel.frame.maxY - 16),
                                     to: NSEvent.mouseLocation)
            if gaze != model.gaze { model.gaze = gaze }
        }
        guard !dragging else { return }
        // Hidden panels still hear the pointer, and mustn't open where you can't see them.
        let inside = panel.isOnActiveSpace && contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        guard inside != wasInside, !menuOpen else { return }
        wasInside = inside
        opening?.cancel()
        closing?.cancel()
        switch (model.mode, inside) {
        case (.closed, true):
            opening = after(0.12) { $0.model.show($0.isOnCompanion ? .detail(.agents) : .overview) }
        case (.alert, _):
            model.holdAlert(for: inside ? nil : 2)
        case (_, false):
            closing = after(0.35) { $0.close() }
        default: break
        }
    }

    /// A panel that shrinks can leave the pointer outside it. That isn't the same as moving away, so
    /// allow time to come back before closing.
    private func panelResized() {
        let inside = contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside
        wasInside = inside
        closing?.cancel()
        if isOpen, !inside, !openedByKey { closing = after(3) { $0.close() } }
    }

    private func after(_ delay: TimeInterval, _ work: @escaping (PanelController) -> Void) -> DispatchWorkItem {
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self { work(self) } } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return item
    }

    private func close() {
        openedByKey = false
        model.show(.closed)
        panel.ignoresMouseEvents = true
        wasInside = contains(NSEvent.mouseLocation)
        if panel.isKeyWindow { panel.resignKey(); panel.orderOut(nil); panel.orderFrontRegardless() }
    }

    // MARK: Keyboard

    func toggle() {
        if isOpen { return close() }
        guard panel.isOnActiveSpace else { return }
        openedByKey = true
        model.show(.overview)
        panel.makeKeyAndOrderFront(nil)
    }

    private func key(_ event: NSEvent) -> Bool {
        if Int(event.keyCode) == kVK_Escape {
            if model.mode == .overview || model.mode == .alert { close() } else { model.show(.overview) }
            return true
        }
        guard isOpen, let number = event.charactersIgnoringModifiers.flatMap({ Int($0) }), let badge = Badge(rawValue: number - 1), model.badges.contains(badge) else { return false }
        model.show(.detail(badge))
        return true
    }
}

/// One system-wide shortcut, through the Carbon API, which needs no permission.
enum HotKey {
    static var action: (() -> Void)?
    private static var ref: EventHotKeyRef?

    static func register(key: Int, modifiers: Int, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in HotKey.action?(); return noErr }, 1, &spec, nil, nil)
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: 0x4C4E5944, id: 1),
                                         GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("Lanyard: shortcut not registered (\(status))") }
    }
}
