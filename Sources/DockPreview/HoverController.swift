import AppKit
import ApplicationServices

@MainActor
final class HoverController: NSObject {
    private let preferences: Preferences
    private let access: DockAccess
    private let capture: WindowCapture
    private let panel: PreviewPanel
    private lazy var observation = WindowObservation { [weak self] in self?.windowChanged() }
    private let peek: WindowPeek
    private var peekNeedsRefresh = false
    private var interruptedPeekCard: CGWindowID?
    private var monitors: [Any] = []
    private var movement: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var spinner: Task<Void, Never>?
    private var edgeReveal: Task<Void, Never>?
    private var menuWatch: Task<Void, Never>?
    private var generation = 0
    private var target: DockTarget?
    private var presentedWindows: [PreviewWindow] = []
    private var closedWindows = Set<CGWindowID>()
    private var hasEnumerated = false

    init(preferences: Preferences, access: DockAccess, capture: WindowCapture, panel: PreviewPanel) {
        self.preferences = preferences
        self.access = access
        self.capture = capture
        self.panel = panel
        peek = WindowPeek(capture: { window, size in try await capture.peekImage(for: window, size: size) })
        super.init()
        panel.onHoverGeometryChanged = { [weak self] in self?.updatePeek(at: NSEvent.mouseLocation) }
    }

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) { monitors.append(monitor) }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(environmentChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(environmentChanged), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(applicationDisappeared), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(applicationActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(applicationDisappeared), name: NSWorkspace.didHideApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func handle(_ event: NSEvent) {
        if event.type == .mouseMoved {
            // Remove the overlay before the coalesced Dock hit test.
            updatePeek(at: NSEvent.mouseLocation)
            guard movement == nil else { return }
            movement = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(28)) } catch { return }
                guard let self else { return }
                movement = nil
                let point = NSEvent.mouseLocation
                guard NSEvent.pressedMouseButtons == 0 else {
                    if !panel.contains(point) { dismiss() }
                    return
                }
                pointerMoved(to: point)
            }
        } else {
            interruptPeek()
            if panel.isEventTarget(for: event) || panel.contains(NSEvent.mouseLocation) {
                // A move queued just before mouse-down must not dismiss the card during AppKit tracking.
                movement?.cancel()
                movement = nil
                leaving?.cancel()
                leaving = nil
            } else if target != nil || movement != nil || edgeReveal != nil {
                dismiss()
            }
        }
    }

    private func eligiblePeekWindow(_ window: PreviewWindow?) -> PreviewWindow? {
        guard preferences.showsWindowOnThumbnailHover, !peekNeedsRefresh,
              NSEvent.pressedMouseButtons == 0, let target,
              let window, window.id != interruptedPeekCard,
              target.contains(window), presentedWindows.contains(window) else { return nil }
        return window
    }

    private func updatePeek(at point: CGPoint) {
        let card = panel.windowUnderPointer(at: point)
        if card?.id != interruptedPeekCard { interruptedPeekCard = nil }
        let ticket = generation
        peek.update(eligiblePeekWindow(card)) { [weak self] window in
            guard let self, generation == ticket else { return false }
            return eligiblePeekWindow(panel.windowUnderPointer(at: NSEvent.mouseLocation)) == window
        }
    }

    private func interruptPeek() {
        interruptedPeekCard = panel.windowUnderPointer(at: NSEvent.mouseLocation)?.id
        peek.clear()
    }

    func pointerMoved(to point: CGPoint) {
        if panel.contains(point) {
            leaving?.cancel()
            leaving = nil
            return
        }
        guard let hit = access.item(at: point) else {
            guard target != nil else {
                retryWhenDockMayBeRevealing(at: point)
                return
            }
            if panel.frame == nil { dismiss(); return }
            guard leaving == nil else { return }
            let delay = preferences.dismissalDelayMilliseconds
            leaving = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self else { return }
                leaving = nil
                let now = NSEvent.mouseLocation
                if panel.contains(now) { return }
                if let next = access.item(at: now) { accept(next) } else { dismiss() }
            }
            return
        }
        accept(hit)
    }

    // Auto-hidden Dock can slide under a stationary pointer after the last mouse event.
    // Retry only at the outer edge, and only for a bounded period.
    private func retryWhenDockMayBeRevealing(at point: CGPoint) {
        guard NSScreen.screens.contains(where: { screen in
            let rect = screen.frame
            return rect.contains(point) && min(point.y - rect.minY, point.x - rect.minX, rect.maxX - point.x) <= 6
        }) else {
            edgeReveal?.cancel()
            edgeReveal = nil
            return
        }
        guard edgeReveal == nil, AXIsProcessTrusted() else { return }
        edgeReveal = Task { [weak self] in
            for delay in [180, 300, 400] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, target == nil else { return }
                if let hit = access.item(at: NSEvent.mouseLocation) {
                    edgeReveal = nil
                    accept(hit)
                    return
                }
            }
            self?.edgeReveal = nil
        }
    }

    private func accept(_ hit: DockTarget) {
        leaving?.cancel()
        leaving = nil
        if let current = target, current.pid == hit.pid, current.windowProxy == hit.windowProxy {
            target = hit
            if current.frame != hit.frame, !presentedWindows.isEmpty { render(presentedWindows, on: hit) }
            return
        }
        if access.isMenuOpen() {
            if target != nil { dismiss() }
            return
        }
        let switchingPreview = panel.frame != nil
        if switchingPreview { panel.pauseThumbnailCaptures() }
        resetTarget()
        target = hit
        // The Dock does not support AX menu open/close notifications on its app or icons.
        menuWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                guard let self else { return }
                if access.isMenuOpen() {
                    dismiss()
                    return
                }
            }
        }
        let ticket = generation
        let delay = switchingPreview ? 0 : preferences.previewDelayMilliseconds
        loading = Task { [weak self] in
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            }
            guard let self, generation == ticket else { return }
            observation.begin(pid: hit.pid)
            spinner = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
                guard let self, generation == ticket, let target else { return }
                panel.showMessage(preferences.text("Loading windows…", "正在读取窗口…", traditionalChinese: "正在讀取視窗…", japanese: "ウインドウを読み込み中…"), target: target)
            }
            await load(for: hit, ticket: ticket)
        }
    }

    private func load(for hit: DockTarget, ticket: Int) async {
        do {
            let windows = try await capture.windows(for: hit.pid, proxy: hit.windowProxy)
            guard !Task.isCancelled, generation == ticket, let target else { return }
            spinner?.cancel()
            hasEnumerated = true
            peekNeedsRefresh = false
            observation.begin(pid: windows.first?.pid ?? target.windowProxy?.ownerPID ?? target.pid)
            observation.reconcileWindows()
            if windows.isEmpty {
                presentedWindows = []
                panel.hide()
            } else { render(windows, on: target) }
        } catch {
            guard !Task.isCancelled, generation == ticket, let target else { return }
            spinner?.cancel()
            presentedWindows = []
            if (error as? WindowCaptureError) == .screenCapturePermissionRequired || !CGPreflightScreenCaptureAccess() {
                panel.showMessage(preferences.text("Allow Screen Recording to see window previews.", "允许屏幕录制后即可查看窗口预览。", traditionalChinese: "允許螢幕錄製後即可查看視窗預覽。", japanese: "プレビューには画面収録の許可が必要です。"), target: target,
                                  actionTitle: preferences.text("Allow…", "前往授权…", traditionalChinese: "前往授權…", japanese: "許可する…")) { [weak self] in
                    guard let self, generation == ticket else { return }
                    dismiss()
                    Permissions.requestScreenRecording()
                }
            } else {
                panel.showMessage(preferences.text("Couldn’t read these windows.", "暂时无法读取此应用的窗口。", traditionalChinese: "暫時無法讀取此 App 的視窗。", japanese: "ウインドウを読み込めませんでした。"), target: target,
                                  actionTitle: preferences.text("Retry", "重试", traditionalChinese: "重試", japanese: "再試行")) { [weak self] in
                    guard let self, generation == ticket else { return }
                    reloadNow()
                }
            }
        }
    }

    private func render(_ windows: [PreviewWindow], on target: DockTarget) {
        let windows = windows.filter { !closedWindows.contains($0.id) }
        presentedWindows = windows
        panel.show(windows: windows, target: target, onSelect: { [weak self] window in
            guard let self, let active = self.target, active.pid == target.pid,
                  active.windowProxy == target.windowProxy, active.contains(window) else { return }
            interruptPeek()
            let ticket = generation
            // Let AppKit finish dispatching the click before transferring activation.
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == ticket else { return }
                selectWindow(window, on: active, ticket: ticket)
            }
        }, onClose: { [weak self] window in
            guard let self, let active = self.target, active.pid == target.pid,
                  active.windowProxy == target.windowProxy, active.contains(window) else { return }
            closeWindow(window)
        }, onThumbnail: { [weak self] window, size in
            guard let self else { return nil }
            return try? await capture.thumbnail(for: window, size: size)
        })
    }

    private func selectWindow(_ window: PreviewWindow, on target: DockTarget, ticket: Int) {
        if access.focus(window) { dismiss(); return }
        panel.showMessage(preferences.text("Couldn’t select this window.", "无法定位这个窗口。", traditionalChinese: "無法定位這個視窗。", japanese: "このウインドウを選択できません。"), target: target,
                          actionTitle: preferences.text("Refresh", "刷新", traditionalChinese: "重新整理", japanese: "更新")) { [weak self] in
            guard let self, generation == ticket else { return }
            reloadNow()
        }
    }

    private func closeWindow(_ window: PreviewWindow) {
        interruptPeek()
        guard let element = access.close(window) else {
            NSSound.beep()
            return
        }
        let ticket = generation
        Task { [weak self] in
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(125))
                guard let self, generation == ticket, let target else { return }
                if access.hasClosed(element, for: window.pid) {
                    closedWindows.insert(window.id)
                    render(presentedWindows, on: target)
                    scheduleRefresh()
                    return
                }
            }
        }
    }

    private func scheduleRefresh() {
        guard hasEnumerated else { return }
        refresh?.cancel()
        refresh = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            self?.reloadNow()
        }
    }

    private func windowChanged() {
        peekNeedsRefresh = true
        interruptPeek()
        scheduleRefresh()
    }

    private func reloadNow() {
        guard let target else { return }
        loading?.cancel()
        let ticket = generation
        loading = Task { [weak self] in await self?.load(for: target, ticket: ticket) }
    }

    @objc private func environmentChanged(_ note: Notification) { dismiss() }

    @objc private func applicationActivated(_ note: Notification) { interruptPeek() }

    @objc private func applicationDisappeared(_ note: Notification) {
        guard let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let target else { return }
        if target.pid == application.processIdentifier || target.windowProxy?.ownerPID == application.processIdentifier {
            dismiss()
        }
    }

    func dismiss() {
        resetTarget()
        panel.hide()
        capture.reset()
    }

    private func resetTarget() {
        peek.clear()
        peekNeedsRefresh = false
        interruptedPeekCard = nil
        generation &+= 1
        for task in [movement, loading, leaving, refresh, spinner, edgeReveal, menuWatch] { task?.cancel() }
        movement = nil
        edgeReveal = nil
        menuWatch = nil
        loading = nil
        leaving = nil
        refresh = nil
        spinner = nil
        hasEnumerated = false
        target = nil
        presentedWindows = []
        closedWindows.removeAll()
        observation.stop()
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        dismiss()
    }
}
