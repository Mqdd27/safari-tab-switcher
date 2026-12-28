import Carbon.HIToolbox
import Cocoa
import ScreenCaptureKit
import ServiceManagement
import SwiftUI

let safariID = "com.apple.Safari"

// MARK: - Recent order

struct Recent<T: Hashable> {
    private(set) var list: [T] = []

    mutating func touch(_ item: T) {
        list.removeAll { $0 == item }
        list.insert(item, at: 0)
        // Closed tabs are never reported, so cap the list instead of tracking them.
        if list.count > 500 { list.removeLast() }
    }

    /// Visited tabs first (newest first), then the rest in tab-bar order.
    func order(_ live: [T]) -> [T] {
        let alive = Set(live), seen = Set(list)
        return list.filter(alive.contains) + live.filter { !seen.contains($0) }
    }
}

func wrap(_ index: Int, _ step: Int, _ count: Int) -> Int { ((index + step) % count + count) % count }

/// Running an AppleScript keeps the main run loop going, so timers, hotkeys, and clicks can fire in the middle
/// of an action. Anything that talks to Safari or changes the cycle goes through here and waits its turn.
enum Serial {
    private(set) static var running = false
    private static var waiting: [() -> Void] = []

    static func run(_ action: @escaping () -> Void) {
        waiting.append(action)
        guard !running else { return }
        running = true
        while !waiting.isEmpty { waiting.removeFirst()() }
        running = false
    }
}

// MARK: - Safari through Automation

struct Tab: Equatable {
    let id: Int
    var url: String
    var title: String
}

/// Safari doesn't expose tab identifiers, so keep our own by matching each new tab list to the previous one.
struct TabList {
    private(set) var tabs: [Tab] = []
    private static var nextID = 1

    mutating func update(_ new: [(url: String, title: String)]) {
        let old = tabs
        var ids = [Int?](repeating: nil, count: new.count)
        // Tabs before and after a change keep their place.
        var head = 0
        while head < min(old.count, new.count), old[head].url == new[head].url { ids[head] = old[head].id; head += 1 }
        var tail = 0
        while tail < min(old.count, new.count) - head, old[old.count - 1 - tail].url == new[new.count - 1 - tail].url {
            ids[new.count - 1 - tail] = old[old.count - 1 - tail].id
            tail += 1
        }
        // Moved tabs keep their URL.
        var left = Array(old[head..<(old.count - tail)])
        for i in head..<(new.count - tail) {
            if let match = left.firstIndex(where: { $0.url == new[i].url }) { ids[i] = left.remove(at: match).id }
        }
        // The same number of leftovers means those tabs navigated.
        let open = ids.indices.filter { ids[$0] == nil }
        if open.count == left.count { for (i, tab) in zip(open, left) { ids[i] = tab.id } }
        tabs = new.enumerated().map { i, tab in
            if ids[i] == nil { ids[i] = Self.nextID; Self.nextID += 1 }
            return Tab(id: ids[i]!, url: tab.url, title: tab.title)
        }
    }
}

struct Snapshot {
    let window: Int
    /// Top-left origin, as Safari reports it.
    let frame: CGRect
    let tabs: [Tab]
    let selected: Int
}

enum Safari {
    private static var windows: [Int: TabList] = [:]

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: safariID).isEmpty }

    static func source(_ body: String) -> String {
        "with timeout of 1 seconds\ntell application id \"\(safariID)\"\n\(body)\nend tell\nend timeout"
    }
    static let readBody = """
        set w to front window
        set b to bounds of w
        return {id of w, index of current tab of w, URL of tabs of w, name of tabs of w, ¬
            item 1 of b, item 2 of b, item 3 of b, item 4 of b}
        """
    static func selectBody(_ tab: Int, _ window: Int) -> String {
        "set current tab of window id \(window) to tab \(tab) of window id \(window)"
    }
    static func closeBody(_ tab: Int, _ window: Int) -> String { "close tab \(tab) of window id \(window)" }
    static func reloadBody(_ tab: Int, _ window: Int) -> String {
        "set URL of tab \(tab) of window id \(window) to (get URL of tab \(tab) of window id \(window))"
    }
    private static let read = NSAppleScript(source: source(readBody))

    static func snapshot() -> Snapshot? {
        // Sending an event to Safari would launch it.
        guard isRunning, let result = read?.executeAndReturnError(nil), result.numberOfItems == 8,
              let urls = result.atIndex(3), let titles = result.atIndex(4), urls.numberOfItems > 0,
              urls.numberOfItems == titles.numberOfItems else { return nil }
        // Empty tabs have no URL and come back as a type descriptor.
        func text(_ item: NSAppleEventDescriptor?) -> String {
            item?.descriptorType == typeType ? "" : item?.stringValue ?? ""
        }
        func number(_ index: Int) -> Int { Int(result.atIndex(index)?.int32Value ?? 0) }
        let window = number(1), current = number(2)
        var list = windows[window] ?? TabList()
        list.update((1...urls.numberOfItems).map { (text(urls.atIndex($0)), text(titles.atIndex($0))) })
        windows[window] = list
        guard list.tabs.indices.contains(current - 1) else { return nil }
        return Snapshot(window: window,
                        frame: CGRect(x: number(5), y: number(6), width: number(7) - number(5), height: number(8) - number(6)),
                        tabs: list.tabs, selected: list.tabs[current - 1].id)
    }

    /// Looks the tab up again right before acting, so a changed tab bar can't redirect the command.
    static func run(_ body: (Int, Int) -> String, on tab: Int, in window: Int) -> Bool {
        guard let snap = snapshot(), snap.window == window,
              let index = snap.tabs.firstIndex(where: { $0.id == tab }) else { return false }
        var error: NSDictionary?
        _ = NSAppleScript(source: source(body(index + 1, window)))?.executeAndReturnError(&error)
        if let error { NSLog("AppleScript: %@", error) }
        return error == nil
    }
}

// MARK: - Overlay

final class Model: ObservableObject {
    @Published var cards: [Tab] = []
    @Published var selection = 0
    @Published var thumbs: [Int: NSImage] = [:]
    var onPick: (Int) -> Void = { _ in }
    var onClose: () -> Void = {}
}

struct Overlay: View {
    static let card = CGSize(width: 176, height: 138), gap: CGFloat = 8, pad: CGFloat = 12, footer: CGFloat = 30

    static func size(count: Int, limit: CGSize) -> CGSize {
        let columns = CGFloat(min(max(count, 2), 5)), rows = CGFloat((count + 4) / 5)
        return CGSize(width: min(columns * (card.width + gap) - gap + pad * 2, limit.width),
                      height: min(rows * (card.height + gap) - gap + pad * 2 + footer, limit.height))
    }

    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.card.width), spacing: Self.gap),
                                             count: min(max(model.cards.count, 1), 5)),
                              alignment: .leading, spacing: Self.gap) {
                        ForEach(Array(model.cards.enumerated()), id: \.element.id) { index, card in
                            cardView(card, selected: index == model.selection)
                                .onTapGesture { model.onPick(index) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Self.pad)
                }
                .onChange(of: model.selection) { _, index in
                    if model.cards.indices.contains(index) { scroll.scrollTo(model.cards[index].id) }
                }
            }
            HStack(spacing: 15) { hint("W", "Close"); hint("R", "Reload") }
                .padding(.leading, 12)
                .frame(height: Self.footer, alignment: .top)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.2)))
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Text("⌃\(key)").fontWeight(.medium)
            Text(label).foregroundStyle(.secondary)
        }.font(.system(size: 11))
    }

    private func cardView(_ card: Tab, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Rectangle().fill(.primary.opacity(0.06))
                if let thumb = model.thumbs[card.id] {
                    Image(nsImage: thumb).resizable().scaledToFill()
                        .frame(width: 160, height: 99, alignment: .top)
                } else {
                    icon(card, 36)
                }
            }
            .frame(width: 160, height: 99)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topLeading) {
                if selected {
                    Button(action: model.onClose) {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 16, height: 16).background(Circle().fill(.black.opacity(0.75)))
                    }
                    .buttonStyle(.plain).padding(3).accessibilityLabel("Close tab")
                }
            }
            HStack(spacing: 6) {
                icon(card, 14)
                Text(card.title.isEmpty ? "Untitled" : card.title).font(.system(size: 12)).lineLimit(1)
            }
        }
        .padding(8)
        .frame(width: Self.card.width, height: Self.card.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(selected ? 0.22 : 0)))
        .contentShape(Rectangle())
    }

    /// Safari's favicons aren't available through Automation, so use the site's first letter.
    private func icon(_ card: Tab, _ size: CGFloat) -> some View {
        let host = (URL(string: card.url)?.host() ?? "").replacingOccurrences(of: "www.", with: "")
        let hue = Double(host.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }) / 360
        return Text(host.first.map { String($0).uppercased() } ?? "•")
            .font(.system(size: size * 0.62, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.24)
                .fill(host.isEmpty ? Color.gray : Color(hue: hue, saturation: 0.6, brightness: 0.65)))
            .accessibilityHidden(true)
    }
}

/// The panel never becomes key, so clicks must work on the first press.
final class ClickableHost: NSHostingView<Overlay> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Switcher

final class Switcher {
    let model = Model()
    private var recent = Recent<Int>()
    private var state: Snapshot?
    private var pendingShow: DispatchWorkItem?
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    /// Called when a cycle ends by mouse or because no tabs are left.
    var onEnd: () -> Void = {}

    init() {
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = ClickableHost(rootView: Overlay(model: model))
        model.onPick = { [weak self] index in Serial.run { self?.model.selection = index; self?.commit() } }
        model.onClose = { [weak self] in Serial.run { self?.closeSelected() } }
    }

    func advance(_ step: Int) {
        if state == nil {
            guard let snap = Safari.snapshot() else { return }
            state = snap
            if recent.list.first != snap.selected { recent.touch(snap.selected) }
            model.cards = recent.order(snap.tabs.map(\.id)).compactMap { id in snap.tabs.first { $0.id == id } }
            model.selection = 0
            capture(snap)
            // A quick tap switches without flashing the overlay.
            let show = DispatchWorkItem { [weak self] in self?.show() }
            pendingShow = show
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: show)
        }
        model.selection = wrap(model.selection, step, model.cards.count)
    }

    func commit() {
        pendingShow?.cancel()
        guard let snap = state, model.cards.indices.contains(model.selection) else { return end() }
        let tab = model.cards[model.selection].id
        if tab == snap.selected || Safari.run(Safari.selectBody, on: tab, in: snap.window) { recent.touch(tab) }
        end()
        captureSoon()
    }

    func end() {
        pendingShow?.cancel()
        state = nil
        panel.orderOut(nil)
        onEnd()
    }

    func closeSelected() {
        guard let snap = state, let card = selectedCard else { return }
        guard Safari.run(Safari.closeBody, on: card.id, in: snap.window) else { return NSSound.beep() }
        model.cards.removeAll { $0.id == card.id }
        model.thumbs[card.id] = nil
        if model.cards.isEmpty { return end() }
        model.selection = min(model.selection, model.cards.count - 1)
        // Closing the current tab makes Safari pick another one.
        if let snap = Safari.snapshot() { state = snap }
        if panel.isVisible { show() }
    }

    func reloadSelected() {
        guard let snap = state, let card = selectedCard else { return }
        if card.url.isEmpty || !Safari.run(Safari.reloadBody, on: card.id, in: snap.window) { NSSound.beep() }
    }

    private var selectedCard: Tab? {
        model.cards.indices.contains(model.selection) ? model.cards[model.selection] : nil
    }

    private func show() {
        guard let state, let primary = NSScreen.screens.first else { return }
        // Safari reports a top-left origin, AppKit uses a bottom-left one.
        var target = state.frame
        target.origin.y = primary.frame.maxY - target.maxY
        let center = CGPoint(x: target.midX, y: target.midY)
        let area = (NSScreen.screens.first { $0.frame.contains(center) } ?? primary).visibleFrame
        let size = Overlay.size(count: model.cards.count,
                                limit: CGSize(width: area.width * 0.95, height: area.height * 0.9))
        let x = min(max(center.x - size.width / 2, area.minX), area.maxX - size.width)
        let y = min(max(center.y - size.height / 2, area.minY), area.maxY - size.height)
        panel.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
        panel.orderFrontRegardless()
    }

    // MARK: Tracking

    /// Automation has no change notifications, so this runs every second while Safari is in front.
    func poll() {
        guard state == nil, let snap = Safari.snapshot(), snap.selected != recent.list.first else { return }
        recent.touch(snap.selected)
        captureSoon()
    }

    private func captureSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            Serial.run { if let self, self.state == nil, let snap = Safari.snapshot() { self.capture(snap) } }
        }
    }

    /// Captures only Safari's own window, so nothing else on screen ends up in a thumbnail.
    private func capture(_ snap: Snapshot) {
        guard CGPreflightScreenCaptureAccess() else { return }
        // ponytail: fixed toolbar + tab bar height; a sidebar or favorites bar shows up in the preview.
        let bar: CGFloat = 88
        guard snap.frame.width > 50, snap.frame.height > bar + 50 else { return }
        Task { @MainActor [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
                  let match = content.windows.first(where: {
                      Int($0.windowID) == snap.window && $0.owningApplication?.bundleIdentifier == safariID
                  }) else { return }
            let scale = 480 / snap.frame.width
            let config = SCStreamConfiguration()
            config.width = 480
            config.height = Int(snap.frame.height * scale)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            guard let shot = try? await SCScreenshotManager.captureImage(
                      contentFilter: SCContentFilter(desktopIndependentWindow: match), configuration: config),
                  let page = shot.cropping(to: CGRect(x: 0, y: bar * scale, width: 480,
                                                      height: min((snap.frame.height - bar) * scale, 297))) else { return }
            Serial.run {
                // The tab may have changed while the capture was running.
                guard Safari.snapshot()?.selected == snap.selected else { return }
                self?.model.thumbs[snap.selected] = NSImage(cgImage: page, size: .zero)
            }
        }
    }
}

// MARK: - Permission

enum Access {
    /// Blocks while macOS shows its prompt, so call it with `prompt` off the main thread only.
    static func safari(prompt: Bool) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: safariID)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, prompt) == noErr
    }
}

// MARK: - Hotkeys

/// System hotkeys need no permission.
final class Hotkeys {
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private static var all: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static let handler: Void = {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            if let action = Hotkeys.all[id.id] { Serial.run(action) }
            return noErr
        }, 1, &spec, nil, nil)
    }()

    func register(_ keys: [(key: Int, modifiers: Int, action: () -> Void)]) {
        guard refs.isEmpty else { return }
        _ = Self.handler
        for item in keys {
            let id = Self.nextID
            Self.nextID += 1
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(UInt32(item.key), UInt32(item.modifiers),
                                             EventHotKeyID(signature: 0x53545357, id: id), // "STSW"
                                             GetApplicationEventTarget(), 0, &ref)
            guard result == noErr, let ref else { NSLog("Hotkey %d failed: %d", item.key, result); continue }
            refs.append(ref)
            actions[id] = item.action
            Self.all[id] = item.action
        }
    }

    func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        actions.keys.forEach { Self.all[$0] = nil }
        refs = []
        actions = [:]
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate {
    private let switcher = Switcher()
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let access = NSMenuItem(title: "Allow Access to Safari…", action: #selector(openAccess), keyEquivalent: "")
    private let previews = NSMenuItem(title: "Enable Page Previews…", action: #selector(enablePreviews), keyEquivalent: "")
    private let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    private let tabKeys = Hotkeys(), heldKeys = Hotkeys()
    private var holdTimer: Timer?
    private var pollTimer: Timer?
    private var granted = false, asked = false

    func applicationDidFinishLaunching(_ note: Notification) {
        // Start at login by default, once, so turning it off later sticks.
        // Not while running straight from the disk image, which won't be there next time.
        if Bundle.main.bundlePath.contains("/Applications/"), !UserDefaults.standard.bool(forKey: "loginConfigured") {
            do {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: "loginConfigured")
            } catch { NSLog("Launch at login failed: %@", error.localizedDescription) }
        }
        let menu = NSMenu()
        access.target = self
        previews.target = self
        previews.isHidden = CGPreflightScreenCaptureAccess()
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(access)
        menu.addItem(previews)
        menu.addItem(login)
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        status.menu = menu
        showAccess(false)

        switcher.onEnd = { [weak self] in self?.stopHolding() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Serial.run { self?.update() }
        }
        Serial.run { self.update() }
    }

    private func showAccess(_ granted: Bool) {
        access.isHidden = granted
        status.button?.image = NSImage(systemSymbolName: granted ? "square.on.square" : "exclamationmark.triangle",
                                       accessibilityDescription: "Safari Tab Switcher")
    }

    /// Ctrl+Tab is only taken over while Safari is in front.
    private func update() {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == safariID else {
            tabKeys.unregister()
            pollTimer?.invalidate()
            pollTimer = nil
            if holdTimer != nil { switcher.end() }
            return
        }
        guard granted || Access.safari(prompt: false) else {
            // The first visit to Safari asks; after that, the menu item opens System Settings.
            guard !asked else { return }
            asked = true
            DispatchQueue.global().async {
                let allowed = Access.safari(prompt: true)
                DispatchQueue.main.async { if allowed { Serial.run { self.update() } } }
            }
            return
        }
        granted = true
        showAccess(true)
        tabKeys.register([(kVK_Tab, controlKey, { [weak self] in self?.tabPressed(1) }),
                          (kVK_Tab, controlKey | shiftKey, { [weak self] in self?.tabPressed(-1) })])
        if pollTimer == nil {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Serial.run { self?.switcher.poll() }
            }
            switcher.poll()
        }
    }

    private func tabPressed(_ step: Int) {
        if holdTimer == nil {
            let switcher = switcher
            heldKeys.register([(kVK_Escape, controlKey, { switcher.end() }),
                               (kVK_ANSI_W, controlKey, { switcher.closeSelected() }),
                               (kVK_ANSI_R, controlKey, { switcher.reloadSelected() })])
            // Hotkeys don't report the Control release, so check for it while the key is held.
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { _ in
                // Skip rather than queue: the next tick checks again.
                guard !Serial.running, !CGEventSource.flagsState(.combinedSessionState).contains(.maskControl) else { return }
                Serial.run { switcher.commit() }
            }
            RunLoop.main.add(timer, forMode: .common)
            holdTimer = timer
        }
        switcher.advance(step)
    }

    private func stopHolding() {
        holdTimer?.invalidate()
        holdTimer = nil
        heldKeys.unregister()
    }

    @objc private func openAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }

    @objc private func enablePreviews() {
        if !CGRequestScreenCaptureAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}
