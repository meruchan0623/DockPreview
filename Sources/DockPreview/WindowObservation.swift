import ApplicationServices
import Foundation

private let observedWindowChanged = Notification.Name("DockPreviewObservedWindowChanged")

/// Registration can involve several cross-process requests per window. Only the
/// selected application's notifications run on the main loop, never its setup.
@MainActor
final class WindowObservation: NSObject {
    private let worker = DispatchQueue(label: "DockPreview.window-observation", qos: .utility)
    private let changed: () -> Void
    private var current: Registration?
    private var runLoopObserver: AXObserver?
    private var updates: DispatchSourceUserDataAdd?

    init(changed: @escaping () -> Void) {
        self.changed = changed
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(observedApplicationChanged),
                                               name: observedWindowChanged, object: nil)
    }

    func begin(pid: pid_t) {
        guard current?.pid != pid else { return }
        stop()
        let watch = Registration(pid: pid)
        current = watch
        let source = DispatchSource.makeUserDataAddSource(queue: worker)
        source.setEventHandler { watch.update() }
        updates = source
        source.resume()
        worker.async { [weak self] in
            guard let observer = watch.create() else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, current === watch else { return }
                runLoopObserver = observer
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            watch.update()
        }
    }

    func reconcileWindows() { updates?.add(data: 1) }

    func stop() {
        current?.cancel()
        if let observer = runLoopObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        updates?.cancel()
        updates = nil
        runLoopObserver = nil
        current = nil
    }

    @objc private func observedApplicationChanged(_ notification: Notification) {
        if let pid = notification.object as? NSNumber, pid.int32Value == current?.pid { changed() }
    }
}

private final class Registration: @unchecked Sendable {
    let pid: pid_t
    private let lock = NSLock()
    private var cancelled = false
    // All the fields below are confined to WindowObservation.worker.
    private let app: AXUIElement
    private var observer: AXObserver?
    private var windows: [(element: AXUIElement, names: Set<String>)] = []
    private let names = [kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
                         kAXWindowResizedNotification, kAXWindowMovedNotification,
                         kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification]

    init(pid: pid_t) {
        self.pid = pid
        app = AXUIElementCreateApplication(pid)
    }

    private var isActive: Bool { lock.withLock { !cancelled } }
    func cancel() { lock.withLock { cancelled = true } }

    func create() -> AXObserver? {
        guard isActive else { return nil }
        var created: AXObserver?
        let result = AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            // Refcon encodes a PID only. No object lifetime crosses the C callback.
            let pid = NSNumber(value: Int32(Int(bitPattern: context)))
            NotificationCenter.default.post(name: observedWindowChanged, object: pid)
        }, &created)
        guard result == .success, let created, isActive else { return nil }
        observer = created
        AXUIElementSetMessagingTimeout(app, 0.15)
        _ = add(kAXWindowCreatedNotification, to: app, using: created)
        return created
    }

    func update() {
        guard isActive, let observer else { return }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let next = value as? [AXUIElement] else { return }
        for old in windows where !next.contains(where: { CFEqual($0, old.element) }) {
            for name in old.names {
                guard isActive else { return }
                AXObserverRemoveNotification(observer, old.element, name as CFString)
            }
        }
        windows = next.map { element in
            (element, windows.first(where: { CFEqual($0.element, element) })?.names ?? [])
        }
        for index in windows.indices {
            guard isActive else { return }
            AXUIElementSetMessagingTimeout(windows[index].element, 0.15)
            for name in names where !windows[index].names.contains(name) {
                guard isActive else { return }
                let status = add(name, to: windows[index].element, using: observer)
                switch status {
                case .success, .notificationAlreadyRegistered, .notificationUnsupported:
                    windows[index].names.insert(name)
                default: break // Transient IPC failures may be retried on the next change.
                }
            }
        }
    }

    private func add(_ name: String, to element: AXUIElement, using observer: AXObserver) -> AXError {
        AXObserverAddNotification(observer, element, name as CFString, UnsafeMutableRawPointer(bitPattern: Int(pid)))
    }
}
