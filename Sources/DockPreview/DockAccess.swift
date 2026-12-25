import AppKit
import ApplicationServices
import SingleWindowActivation

struct DockTarget {
    let pid: pid_t
    let frame: CGRect
    let applicationName: String?
    let windowProxy: WindowCapture.WindowProxy?

    init(pid: pid_t, frame: CGRect, applicationName: String? = nil, windowProxy: WindowCapture.WindowProxy? = nil) {
        self.pid = pid
        self.frame = frame
        self.applicationName = applicationName
        self.windowProxy = windowProxy
    }

    func contains(_ window: PreviewWindow) -> Bool {
        window.pid == pid || window.pid == windowProxy?.ownerPID
    }
}

@MainActor
final class DockAccess {
    private struct Click {
        let pid: pid_t
        let window: AXUIElement
        let origin: CGPoint
        let timestamp: TimeInterval
        let wasMinimized: Bool
    }

    private let system = AXUIElementCreateSystemWide()
    private var dock: (application: NSRunningApplication, element: AXUIElement)?
    private var recentBundle: (path: String, identifier: String?, expiresAt: TimeInterval)?
    private var clickMonitor: Any?
    private var localClickMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var observedActivation: (pid: pid_t, time: TimeInterval)?
    private var click: Click?
    private var pendingClick: Task<Void, Never>?

    init() {
        // Bound AX IPC near screen edges, where hit-testing may contact an unresponsive app.
        AXUIElementSetMessagingTimeout(system, 0.15)
    }

    func isMenuOpen() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        if dock?.application.isTerminated != false {
            guard let application = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
            else { return false }
            let element = AXUIElementCreateApplication(application.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.15)
            dock = (application, element)
        }
        // Dock's hit test can still return the icon while its context menu has focus.
        guard let dock, let focused = value(kAXFocusedUIElementAttribute, of: dock.element),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)
        let role = string(kAXRoleAttribute, of: element)
        return role == kAXMenuRole || role == kAXMenuItemRole
    }

    func item(at mouse: CGPoint) -> DockTarget? {
        let screens = NSScreen.screens.map(\.frame)
        guard let primaryTop = screens.first?.maxY,
              screens.contains(where: { Self.isNearDockEdge(mouse, screen: $0) }),
              AXIsProcessTrusted() else { return nil }

        let quartz = Self.quartzPoint(mouse, primaryTop: primaryTop)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(quartz.x), Float(quartz.y), &hit) == .success,
              let hit else { return nil }

        var owner: pid_t = 0
        guard AXUIElementGetPid(hit, &owner) == .success,
              NSRunningApplication(processIdentifier: owner)?.bundleIdentifier == "com.apple.dock",
              string(kAXRoleAttribute, of: hit) == kAXDockItemRole,
              string(kAXSubroleAttribute, of: hit) == kAXApplicationDockItemSubrole,
              let bounds = frame(of: hit), bounds.contains(quartz),
              let urlValue = value(kAXURLAttribute, of: hit),
              let url = (urlValue as? URL) ?? (urlValue as? String).flatMap(URL.init(string:)),
              url.isFileURL, let app = runningApplication(for: url) else { return nil }

        let applicationName = DockWindowIdentity.nonemptyTitle(app.localizedName) ?? string(kAXTitleAttribute, of: hit)
        return DockTarget(pid: app.processIdentifier, frame: Self.appKitFrame(bounds, primaryTop: primaryTop),
                          applicationName: applicationName, windowProxy: windowProxy(for: app))
    }

    private func windowProxy(for app: NSRunningApplication) -> WindowCapture.WindowProxy? {
        guard let identifier = app.bundleIdentifier, let bundle = app.bundleURL?.resolvingSymlinksInPath() else { return nil }
        var parent = bundle.deletingLastPathComponent()
        while parent.path != "/", parent.pathExtension != "app" {
            parent.deleteLastPathComponent()
        }
        guard parent.pathExtension == "app", let owner = runningApplication(for: parent) else { return nil }
        let mirrors = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == bundle.path
        }
        return .init(ownerPID: owner.processIdentifier, mirrorPIDs: Set(mirrors.map(\.processIdentifier)))
    }

    private func runningApplication(for url: URL) -> NSRunningApplication? {
        let path = url.standardizedFileURL.path
        let now = ProcessInfo.processInfo.systemUptime
        if recentBundle?.path != path || (recentBundle?.expiresAt ?? 0) <= now {
            // Cache bundle metadata briefly. Resolve the live process list on each hit.
            recentBundle = (path, Bundle(url: url)?.bundleIdentifier, now + 2)
        }
        guard let identifier = recentBundle?.identifier else { return nil }

        var resolvedPath: String?
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { app in
            guard !app.isTerminated, app.activationPolicy == .regular, app.processIdentifier != getpid(),
                  let bundleURL = app.bundleURL else { return false }
            if bundleURL.standardizedFileURL.path == path { return true }
            if resolvedPath == nil { resolvedPath = url.resolvingSymlinksInPath().path }
            return bundleURL.resolvingSymlinksInPath().path == resolvedPath
        }
        guard running.count == 1, let app = running.first, !app.isTerminated else { return nil }
        return app
    }

    func focus(_ window: PreviewWindow) -> Bool {
        guard let running = NSRunningApplication(processIdentifier: window.pid), !running.isTerminated,
              let (application, selected) = resolveWindow(window) else { return false }
        if bool(kAXMinimizedAttribute, of: selected) == true,
           !set(kAXMinimizedAttribute, of: selected, to: false) { return false }

        // Select the window within the application before requesting single-window activation.
        _ = set(kAXMainAttribute, of: selected, to: true)
        guard AXUIElementPerformAction(selected, kAXRaiseAction as CFString) == .success else { return false }
        if running.isActive { return true }
        guard let main = value(kAXMainWindowAttribute, of: application), CFEqual(main, selected),
              ActivateFrontWindowOnly(window.pid) else { return false }
        return AXUIElementPerformAction(selected, kAXRaiseAction as CFString) == .success
    }

    func close(_ window: PreviewWindow) -> AXUIElement? {
        guard let (_, selected) = resolveWindow(window, forClosing: true),
              let button = value(kAXCloseButtonAttribute, of: selected),
              CFGetTypeID(button) == AXUIElementGetTypeID(),
              AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success else { return nil }
        return selected
    }

    func hasClosed(_ window: AXUIElement, for pid: pid_t) -> Bool {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.15)
        guard let windows = value(kAXWindowsAttribute, of: application) as? [AXUIElement] else { return false }
        return !windows.contains { CFEqual($0, window) }
    }

    private func resolveWindow(_ window: PreviewWindow, forClosing: Bool = false) -> (AXUIElement, AXUIElement)? {
        guard AXIsProcessTrusted(), let live = liveWindow(id: window.id, pid: window.pid) else { return nil }
        if forClosing, live.title == nil, !live.frameIsUnique { return nil }
        let title = live.title ?? (forClosing ? nil : window.title)

        let application = AXUIElementCreateApplication(window.pid)
        guard let windows = value(kAXWindowsAttribute, of: application) as? [AXUIElement] else { return nil }
        let identities = windows.map { element in
            DockWindowIdentity(title: string(kAXTitleAttribute, of: element), frame: frame(of: element),
                               isMinimized: bool(kAXMinimizedAttribute, of: element) == true)
        }
        let reference = DockWindowIdentity(title: title, frame: live.frame, isMinimized: false)
        guard let index = Self.matchingWindow(reference, among: identities,
                                              liveOffscreenTitleMatches: live.offscreenTitleMatches,
                                              liveFrameIsUnique: live.frameIsUnique),
              string(kAXRoleAttribute, of: windows[index]) == kAXWindowRole else { return nil }
        return (application, windows[index])
    }

    func setSingleWindowClickEnabled(_ enabled: Bool) {
        guard enabled, AXIsProcessTrusted() else {
            stop()
            return
        }
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .otherMouseDown, .flagsChanged
        ]) { [weak self] event in
            // AppKit calls the event monitor on the main thread.
            MainActor.assumeIsolated { self?.handleClickEvent(event) }
        }
        guard clickMonitor != nil else { return }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            self?.cancelClick()
            return event
        }
        let workspace = NSWorkspace.shared
        if let frontmost = workspace.frontmostApplication {
            observedActivation = (frontmost.processIdentifier, 0)
        }
        activationObserver = workspace.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                      object: nil, queue: .main) { [weak self] notification in
            guard let running = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = running.processIdentifier
            MainActor.assumeIsolated {
                guard let self, self.observedActivation?.pid != pid else { return }
                self.observedActivation = (pid, ProcessInfo.processInfo.systemUptime)
            }
        }
    }

    func stop() {
        cancelClick()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        clickMonitor = nil
        localClickMonitor = nil
        activationObserver = nil
        observedActivation = nil
    }

    private func cancelClick() {
        pendingClick?.cancel()
        pendingClick = nil
        click = nil
    }

    private func handleClickEvent(_ event: NSEvent) {
        let modifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]
        let modified = !event.modifierFlags.intersection(modifiers).isEmpty

        switch event.type {
        case .leftMouseDown:
            cancelClick()
            guard !modified, event.clickCount == 1 else { return }
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let origin = event.locationInWindow
            guard let target = item(at: origin), let single = singleWindow(pid: target.pid),
                  single.minimized || target.pid == frontmost else { return }
            click = Click(pid: target.pid, window: single.window, origin: origin,
                          timestamp: event.timestamp, wasMinimized: single.minimized)
        case .leftMouseUp:
            defer { click = nil }
            guard let click, !modified, event.clickCount == 1,
                  Self.isShortClick(from: click.origin, to: event.locationInWindow,
                                    elapsed: event.timestamp - click.timestamp),
                  item(at: event.locationInWindow)?.pid == click.pid else { return }
            pendingClick = Task { @MainActor [weak self] in
                // Let Dock process the original click first. Its normal restore often handles this itself.
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                self?.applyClick(click)
            }
        case .leftMouseDragged, .rightMouseDown, .otherMouseDown:
            cancelClick()
        case .flagsChanged:
            if modified { cancelClick() }
        default:
            break
        }
    }

    private func applyClick(_ click: Click) {
        if let activation = observedActivation, activation.time > click.timestamp {
            // The mouse monitor may deliver its down event after Dock has already activated the app.
            guard click.wasMinimized, activation.pid == click.pid else { return }
        }
        guard let single = singleWindow(pid: click.pid), CFEqual(single.window, click.window),
              single.minimized == click.wasMinimized,
              let running = NSRunningApplication(processIdentifier: click.pid), !running.isTerminated else { return }

        if single.minimized {
            _ = raise(single.window, running: running) {
                set(kAXFrontmostAttribute, of: single.application, to: true) || running.activate(options: [])
            }
        } else if running.isActive, !running.isHidden,
                  let focused = value(kAXFocusedWindowAttribute, of: single.application),
                  CFEqual(focused, single.window), !hasSheet(in: single.window) {
            _ = set(kAXMinimizedAttribute, of: single.window, to: true)
        }
    }

    private func singleWindow(pid: pid_t) -> (application: AXUIElement, window: AXUIElement, minimized: Bool)? {
        guard AXIsProcessTrusted() else { return nil }
        let application = AXUIElementCreateApplication(pid)
        guard let windows = value(kAXWindowsAttribute, of: application) as? [AXUIElement],
              windows.count == 1, let window = windows.first,
              string(kAXRoleAttribute, of: window) == kAXWindowRole,
              string(kAXSubroleAttribute, of: window) == kAXStandardWindowSubrole,
              let minimized = bool(kAXMinimizedAttribute, of: window) else { return nil }
        return (application, window, minimized)
    }

    private func hasSheet(in window: AXUIElement) -> Bool {
        guard let children = value(kAXChildrenAttribute, of: window) as? [AXUIElement] else { return false }
        return children.contains { string(kAXRoleAttribute, of: $0) == kAXSheetRole }
    }

    private func raise(_ window: AXUIElement, running: NSRunningApplication, activate: () -> Bool) -> Bool {
        if bool(kAXMinimizedAttribute, of: window) == true,
           !set(kAXMinimizedAttribute, of: window, to: false) { return false }

        let madeMain = set(kAXMainAttribute, of: window, to: true)
        let raised = AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
        guard madeMain || raised else { return false }
        let activated = running.isActive || activate()
        if activated, !raised { _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString) }
        return activated
    }

    private func liveWindow(id: CGWindowID, pid: pid_t) -> (title: String?, frame: CGRect, offscreenTitleMatches: Int, frameIsUnique: Bool)? {
        guard let records = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let normalLayer = Int(CGWindowLevelForKey(.normalWindow))
        let ordinaryWindows = records.filter {
            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
                && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == normalLayer
        }
        guard let record = ordinaryWindows.first(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id }),
              let bounds = record[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
              !frame.isEmpty, !frame.isInfinite else { return nil }
        let title = DockWindowIdentity.nonemptyTitle(record[kCGWindowName as String] as? String)
        let frameIsUnique = !ordinaryWindows.contains { other in
            guard (other[kCGWindowNumber as String] as? NSNumber)?.uint32Value != id,
                  let bounds = other[kCGWindowBounds as String] as? NSDictionary,
                  let otherFrame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return PreviewWindow.framesMatch(otherFrame, frame)
        }
        let isOnScreen = record[kCGWindowIsOnscreen as String] as? Bool
        guard let title, isOnScreen != true else { return (title, frame, 0, frameIsUnique) }
        let titleMatches = ordinaryWindows.filter {
            DockWindowIdentity.nonemptyTitle($0[kCGWindowName as String] as? String) == title
        }.count
        if titleMatches == 1, isOnScreen == nil {
            // The onscreen flag is optional. Check the onscreen window list when it was omitted.
            guard let onscreen = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
                  !onscreen.contains(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id }) else {
                return (title, frame, 0, frameIsUnique)
            }
        }
        return (title, frame, titleMatches, frameIsUnique)
    }

    private func value(_ attribute: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private func string(_ attribute: String, of element: AXUIElement) -> String? {
        value(attribute, of: element) as? String
    }

    private func bool(_ attribute: String, of element: AXUIElement) -> Bool? {
        value(attribute, of: element) as? Bool
    }

    @discardableResult
    private func set(_ attribute: String, of element: AXUIElement, to value: Bool) -> Bool {
        AXUIElementSetAttributeValue(element, attribute as CFString, value ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        guard let positionValue = value(kAXPositionAttribute, of: element), CFGetTypeID(positionValue) == AXValueGetTypeID(),
              let sizeValue = value(kAXSizeAttribute, of: element), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size),
              position.x.isFinite, position.y.isFinite,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: position, size: size)
    }
}

struct DockWindowIdentity {
    let title: String?
    let frame: CGRect?
    let isMinimized: Bool

    static func nonemptyTitle(_ title: String?) -> String? {
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return title
    }
}

extension DockAccess {
    nonisolated static func quartzPoint(_ point: CGPoint, primaryTop: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryTop - point.y)
    }

    nonisolated static func appKitFrame(_ frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    nonisolated static func isNearDockEdge(_ point: CGPoint, screen: CGRect) -> Bool {
        let dockDepth: CGFloat = 192
        return screen.contains(point) && (point.x - screen.minX <= dockDepth
            || screen.maxX - point.x <= dockDepth || point.y - screen.minY <= dockDepth)
    }

    nonisolated static func isShortClick(from origin: CGPoint, to end: CGPoint, elapsed: TimeInterval) -> Bool {
        elapsed >= 0 && elapsed < 0.45 && hypot(end.x - origin.x, end.y - origin.y) <= 4
    }

    nonisolated static func matchingWindow(_ reference: DockWindowIdentity, among windows: [DockWindowIdentity],
                                           liveOffscreenTitleMatches: Int = 0, liveFrameIsUnique: Bool = false) -> Int? {
        let title = DockWindowIdentity.nonemptyTitle(reference.title)
        let compatible = windows.indices.filter { index in
            guard let title, let candidateTitle = DockWindowIdentity.nonemptyTitle(windows[index].title) else { return true }
            return title == candidateTitle
        }

        // Missing coordinates cannot exclude a plausible window. An exact title can resolve overlapping windows.
        let possible = compatible.filter { index in
            guard let actual = windows[index].frame, let expected = reference.frame else { return true }
            return PreviewWindow.framesMatch(actual, expected)
        }
        if possible.count == 1, let index = possible.first, let frame = windows[index].frame, reference.frame != nil {
            return frame.isEmpty ? nil : index
        }

        // A minimized window can have different AX and WindowServer frames. Require a unique live title in both lists.
        if liveOffscreenTitleMatches == 1, let title, compatible.count == 1, let index = compatible.first,
           windows[index].isMinimized, DockWindowIdentity.nonemptyTitle(windows[index].title) == title {
            return index
        }

        // Fall back to identical bounds only if neither list has a competing window there.
        guard possible.isEmpty, liveFrameIsUnique, let expected = reference.frame,
              windows.allSatisfy({ $0.frame != nil }) else { return nil }
        let geometric = windows.indices.filter { index in
            windows[index].frame.map { PreviewWindow.framesMatch($0, expected) } == true
        }
        guard geometric.count == 1, let index = geometric.first, windows[index].frame == expected else { return nil }
        return index
    }
}
