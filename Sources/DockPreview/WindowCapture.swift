import ApplicationServices
import CoreGraphics
import Foundation
import ScreenCaptureKit

struct PreviewWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let frame: CGRect

    static func framesMatch(_ left: CGRect, _ right: CGRect) -> Bool {
        abs(left.minX - right.minX) <= 2 && abs(left.minY - right.minY) <= 2
            && abs(left.width - right.width) <= 2 && abs(left.height - right.height) <= 2
    }
}

enum WindowCaptureError: LocalizedError {
    case screenCapturePermissionRequired
    case windowUnavailable
    case invalidSize

    var errorDescription: String? {
        switch self {
        case .screenCapturePermissionRequired: return "Screen Recording access is required."
        case .windowUnavailable: return "This window is no longer available."
        case .invalidSize: return "The window preview size is invalid."
        }
    }
}

@MainActor
final class WindowCapture {
    struct WindowProxy: Equatable {
        let ownerPID: pid_t
        let mirrorPIDs: Set<pid_t>
    }

    struct PixelSize: Hashable {
        let width: Int
        let height: Int
        let usesDisplayResolution: Bool

        init(window: CGSize, bounds: CGSize) throws {
            guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
                  window.width.isFinite, window.height.isFinite, window.width > 0, window.height > 0 else {
                throw WindowCaptureError.invalidSize
            }
            let maximumDimension: CGFloat = 1024
            let scale = min(
                min(bounds.width, maximumDimension) / window.width,
                min(bounds.height, maximumDimension) / window.height
            )
            width = max(1, Int((window.width * scale).rounded()))
            height = max(1, Int((window.height * scale).rounded()))
            usesDisplayResolution = false
        }

        init(displayPixels: CGSize) throws {
            guard let width = Int(exactly: displayPixels.width.rounded()), width > 0,
                  let height = Int(exactly: displayPixels.height.rounded()), height > 0 else {
                throw WindowCaptureError.invalidSize
            }
            self.width = width
            self.height = height
            usesDisplayResolution = true
        }
    }

    struct Source {
        let window: PreviewWindow
        let layer: Int
        var isOnScreen = true
        var bundleIdentifier: String? = nil
        let capture: @MainActor (PixelSize) async throws -> CGImage
    }

    struct AccessibilityWindow: Sendable {
        let role: String
        let subrole: String?
        let title: String?
        let frame: CGRect?
        let isMinimized: Bool
        var hasWindowParent = false

        var isPreviewWindow: Bool {
            guard !hasWindowParent, role == kAXWindowRole else { return false }
            switch subrole {
            case nil, kAXUnknownSubrole, kAXStandardWindowSubrole, kAXDialogSubrole: return true
            default: return false
            }
        }
    }

    private struct CaptureKey: Hashable {
        let pid: pid_t
        let windowID: CGWindowID
        let title: String
        let sourceWidth: CGFloat
        let sourceHeight: CGFloat
        let pixels: PixelSize

        init(window: PreviewWindow, pixels: PixelSize) {
            pid = window.pid
            windowID = window.id
            title = window.title
            sourceWidth = window.frame.width
            sourceHeight = window.frame.height
            self.pixels = pixels
        }
    }

    private struct CaptureRequest {
        let id = UUID()
        let source: Source
        var waiters: [UUID: CheckedContinuation<CGImage, Error>]
        var task: Task<Void, Never>?
    }

    private struct CacheEntry {
        let image: CGImage
        let bytes: Int
        let expires: ContinuousClock.Instant
        var lastAccess: ContinuousClock.Instant
    }

    private struct AccessibilityLookup {
        let selection: UUID
        let pid: pid_t
        let candidates: [Source]
        let proxyPID: pid_t?
        let proxyCandidates: [Source]
    }

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let hasPermission: @MainActor () -> Bool
    private let loadSources: @MainActor () async throws -> [Source]
    private let loadAccessibilityWindows: @MainActor (pid_t) async -> [AccessibilityWindow]?
    private let displayFrames: @MainActor () -> [CGRect]
    private let maximumConcurrentCaptures: Int
    private let maximumCacheBytes: Int
    private let cacheLifetime: Duration
    private let clock = ContinuousClock()

    private var selectedPID: pid_t?
    private var selectedProxy: WindowProxy?
    private var selection = UUID()
    private var sources: [CGWindowID: Source] = [:]
    private var enumerating = false
    private var pendingAccessibilityLookup: AccessibilityLookup?
    private var accessibilityLookups: [UUID: Task<Void, Never>] = [:]
    private var windowWaiters: [UUID: CheckedContinuation<[PreviewWindow], Error>] = [:]
    private var requests: [CaptureKey: CaptureRequest] = [:]
    private var captureQueue: [CaptureKey] = []
    private var activeCaptures = 0
    private var cache: [CaptureKey: CacheEntry] = [:]
    private var cacheBytes = 0
    private var cacheExpiration: Task<Void, Never>?

    convenience init() {
        self.init(hasPermission: CGPreflightScreenCaptureAccess, loadSources: Self.shareableSources,
                  loadAccessibilityWindows: Self.readAccessibilityWindows, displayFrames: Self.activeDisplayFrames)
    }

    init(
        hasPermission: @escaping @MainActor () -> Bool,
        loadSources: @escaping @MainActor () async throws -> [Source],
        loadAccessibilityWindows: @escaping @MainActor (pid_t) async -> [AccessibilityWindow]? = { _ in nil },
        displayFrames: @escaping @MainActor () -> [CGRect] = { [] },
        maximumConcurrentCaptures: Int = 2,
        maximumCacheBytes: Int = 24 * 1024 * 1024,
        cacheLifetime: Duration = .seconds(2)
    ) {
        precondition(maximumConcurrentCaptures > 0 && maximumCacheBytes >= 0)
        self.hasPermission = hasPermission
        self.loadSources = loadSources
        self.loadAccessibilityWindows = loadAccessibilityWindows
        self.displayFrames = displayFrames
        self.maximumConcurrentCaptures = maximumConcurrentCaptures
        self.maximumCacheBytes = maximumCacheBytes
        self.cacheLifetime = cacheLifetime
    }

    func windows(for pid: pid_t, proxy: WindowProxy? = nil) async throws -> [PreviewWindow] {
        try Task.checkCancellation()
        try checkPermission()
        if selectedPID != pid || selectedProxy != proxy {
            reset()
            selectedPID = pid
            selectedProxy = proxy
        }
        guard pid > 0, pid != ownPID else { return [] }

        let currentSelection = selection
        let waiterID = UUID()
        let windows: [PreviewWindow] = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                windowWaiters[waiterID] = continuation
                startEnumeration()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.windowWaiters.removeValue(forKey: waiterID)?.resume(throwing: CancellationError())
            }
        }
        try Task.checkCancellation()
        guard selection == currentSelection else { throw CancellationError() }
        return windows
    }

    /// `size` is the available display area in pixels, including the backing scale.
    func thumbnail(for window: PreviewWindow, size: CGSize) async throws -> CGImage {
        try await image(for: window, pixels: PixelSize(window: window.frame.size, bounds: size))
    }

    func peekImage(for window: PreviewWindow, size: CGSize) async throws -> CGImage {
        try await image(for: window, pixels: PixelSize(displayPixels: size))
    }

    private func image(for window: PreviewWindow, pixels: PixelSize) async throws -> CGImage {
        try Task.checkCancellation()
        try checkPermission()
        guard let source = sources[window.id], source.window == window, !pixels.usesDisplayResolution || source.isOnScreen else {
            throw WindowCaptureError.windowUnavailable
        }
        let key = CaptureKey(window: window, pixels: pixels)
        let now = clock.now
        if let entry = cache[key], entry.expires > now {
            cache[key]?.lastAccess = now
            return entry.image
        }

        let currentSelection = selection
        let waiterID = UUID()
        let image: CGImage = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if requests[key] != nil {
                    requests[key]?.waiters[waiterID] = continuation
                } else {
                    requests[key] = CaptureRequest(source: source, waiters: [waiterID: continuation])
                    captureQueue.append(key)
                    startCaptures()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(waiterID, for: key)
            }
        }
        try Task.checkCancellation()
        guard selection == currentSelection, let current = sources[window.id], current.window == window,
              !pixels.usesDisplayResolution || current.isOnScreen else { throw CancellationError() }
        return image
    }

    func reset() {
        pendingAccessibilityLookup = nil
        accessibilityLookups[selection]?.cancel()
        selectedPID = nil
        selectedProxy = nil
        selection = UUID()
        sources.removeAll()
        let waiters = windowWaiters.values
        windowWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(throwing: CancellationError())
        }
        captureQueue.removeAll()
        for key in Array(requests.keys) {
            cancelCapture(key)
        }
    }

    private func checkPermission() throws {
        guard hasPermission() else {
            reset()
            cache.removeAll()
            cacheBytes = 0
            cacheExpiration?.cancel()
            cacheExpiration = nil
            throw WindowCaptureError.screenCapturePermissionRequired
        }
    }

    private func startEnumeration() {
        guard !enumerating, accessibilityLookups[selection] == nil, pendingAccessibilityLookup == nil else { return }
        enumerating = true
        Task { [weak self, loadSources] in
            guard self?.windowWaiters.isEmpty == false else {
                self?.enumerating = false
                return
            }
            do {
                self?.finishEnumeration(.success(try await loadSources()))
            } catch {
                self?.finishEnumeration(.failure(error))
            }
        }
    }

    private func finishEnumeration(_ result: Result<[Source], Error>) {
        enumerating = false
        guard !windowWaiters.isEmpty, let pid = selectedPID else { return }
        guard case let .success(allSources) = result else {
            resolveWindowWaiters(result.map { _ in [] })
            return
        }
        let candidates = Self.windowCandidates(allSources, for: pid)
        let proxyCandidates = selectedProxy.map { Self.proxyCandidates(allSources, proxy: $0) } ?? []
        guard !candidates.isEmpty || !proxyCandidates.isEmpty else {
            publishWindows([])
            return
        }
        pendingAccessibilityLookup = AccessibilityLookup(selection: selection, pid: pid, candidates: candidates,
                                                          proxyPID: selectedProxy?.ownerPID, proxyCandidates: proxyCandidates)
        startAccessibilityLookup()
    }

    private func startAccessibilityLookup() {
        // Keep one slot for the new selection when canceled AX IPC is still returning.
        guard accessibilityLookups.count < 2, let lookup = pendingAccessibilityLookup else { return }
        pendingAccessibilityLookup = nil
        accessibilityLookups[lookup.selection] = Task { [weak self] in
            let listed = await self?.listWindows(for: lookup) ?? []
            self?.finishAccessibilityLookup(lookup, listed: listed)
        }
    }

    private func listWindows(for lookup: AccessibilityLookup) async -> [Source] {
        if !lookup.candidates.isEmpty, !Task.isCancelled {
            let accessible = await loadAccessibilityWindows(lookup.pid)
            let listed = Self.previewSources(lookup.candidates, accessible: accessible,
                                             displays: accessible == nil ? displayFrames() : [])
            if !listed.isEmpty { return listed }
        }
        guard !Task.isCancelled, let proxyPID = lookup.proxyPID, !lookup.proxyCandidates.isEmpty,
              let accessible = await loadAccessibilityWindows(proxyPID) else { return [] }
        return Self.previewSources(lookup.proxyCandidates, accessible: accessible, displays: [])
    }

    private func finishAccessibilityLookup(_ lookup: AccessibilityLookup, listed: [Source]) {
        accessibilityLookups.removeValue(forKey: lookup.selection)
        defer { startAccessibilityLookup() }
        guard lookup.selection == selection, !windowWaiters.isEmpty else { return }
        publishWindows(listed)
    }

    private func publishWindows(_ listed: [Source]) {
        sources = Dictionary(uniqueKeysWithValues: listed.map { ($0.window.id, $0) })
        for (key, request) in requests where sources[key.windowID]?.window != request.source.window {
            cancelCapture(key)
        }
        resolveWindowWaiters(.success(listed.map(\.window)))
    }

    private func resolveWindowWaiters(_ windows: Result<[PreviewWindow], Error>) {
        let waiters = windowWaiters.values
        windowWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(with: windows)
        }
    }

    private static func windowCandidates(_ sources: [Source], for pid: pid_t) -> [Source] {
        let normalLayer = Int(CGWindowLevelForKey(.normalWindow))
        var seen = Set<CGWindowID>()
        return sources.filter { source in
            let window = source.window
            return window.pid == pid && source.layer == normalLayer && window.id != kCGNullWindowID
                && window.frame.width.isFinite && window.frame.height.isFinite
                && window.frame.width >= 32 && window.frame.height >= 24
                && seen.insert(window.id).inserted
        }
    }

    private static func proxyCandidates(_ sources: [Source], proxy: WindowProxy) -> [Source] {
        let owners = windowCandidates(sources, for: proxy.ownerPID)
        let mirrors = proxy.mirrorPIDs.flatMap { windowCandidates(sources, for: $0) }
            .filter { !$0.isOnScreen }
        return owners.filter { owner in
            let frame = owner.window.frame
            // A nested Dock app may have an offscreen surface for a window owned by its host.
            // Only use a unique, exact bounds match confirmed by the host's AX window list.
            return owner.isOnScreen && mirrors.filter({ $0.window.frame == frame }).count == 1
                && !owners.contains { $0.window.id != owner.window.id && PreviewWindow.framesMatch($0.window.frame, frame) }
        }
    }

    private static func previewSources(_ sources: [Source], accessible: [AccessibilityWindow]?, displays: [CGRect]) -> [Source] {
        // Edge can publish its download bubble as a normal-layer, titled window.
        // Limit this fallback to a visible bubble inside a larger window of the same app.
        let candidates = sources.filter { source in
            guard source.isOnScreen, let bundle = source.bundleIdentifier?.lowercased(),
                  ["com.microsoft.edgemac", "com.microsoft.edgemac.beta", "com.microsoft.edgemac.dev",
                   "com.microsoft.edgemac.canary"].contains(bundle),
                  ["最近的下载记录", "Recent downloads"].contains(source.window.title) else { return true }
            let frame = source.window.frame
            return !sources.contains { host in
                host.isOnScreen && host.window.pid == source.window.pid
                    && host.window.frame.width > frame.width && host.window.frame.height > frame.height
                    && host.window.frame.insetBy(dx: -2, dy: -2).contains(frame)
            }
        }
        guard let accessible else {
            // An app can have no readable AX list. Remove untitled display-top strips in that case.
            return candidates.filter { source in
                let window = source.window
                return normalizedTitle(window.title) != nil || window.frame.height > 48 || !displays.contains { screen in
                    abs(window.frame.minX - screen.minX) <= 2 && abs(window.frame.minY - screen.minY) <= 2
                        && abs(window.frame.width - screen.width) <= 2
                }
            }
        }

        return candidates.filter { source in
            let title = normalizedTitle(source.window.title)
            let frame = source.window.frame
            let geometric = accessible.filter { candidate in
                guard let candidateFrame = candidate.frame else { return false }
                return PreviewWindow.framesMatch(frame, candidateFrame)
            }
            let compatible = geometric.filter { candidate in
                let candidateTitle = normalizedTitle(candidate.title)
                return title == nil || candidateTitle == nil || title == candidateTitle
            }
            if !compatible.isEmpty {
                let titled = title == nil ? [] : compatible.filter { normalizedTitle($0.title) == title }
                let matches = titled.isEmpty ? compatible : titled
                return matches.allSatisfy(\.isPreviewWindow)
            }

            // A minimized window can have discrepant AX and WindowServer frames. Only a unique
            // title in both lists can establish that it is the same ordinary minimized window.
            if !source.isOnScreen, let title,
               sources.filter({ normalizedTitle($0.window.title) == title }).count == 1 {
                let titled = accessible.filter { normalizedTitle($0.title) == title }
                if !titled.isEmpty {
                    return titled.count == 1 && titled[0].isMinimized && titled[0].isPreviewWindow
                }
            }

            // Some apps expose different titles in AX and ScreenCaptureKit.
            // Use identical bounds only when both lists identify one window there.
            guard geometric.count == 1, let candidate = geometric.first,
                  candidate.frame == frame, candidate.isPreviewWindow,
                  accessible.allSatisfy({ $0.frame != nil }) else { return false }
            return !sources.contains { other in
                other.window.id != source.window.id && PreviewWindow.framesMatch(other.window.frame, frame)
            }
        }
    }

    private static func normalizedTitle(_ title: String?) -> String? {
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return title
    }

    private static func readAccessibilityWindows(for pid: pid_t) async -> [AccessibilityWindow]? {
        let load = Task.detached(priority: .userInitiated) { accessibilityWindows(for: pid) }
        return await withTaskCancellationHandler { await load.value } onCancel: { load.cancel() }
    }

    private nonisolated static func accessibilityWindows(for pid: pid_t) -> [AccessibilityWindow]? {
        guard !Task.isCancelled, AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        let messagingTimeout: Float = 0.15
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        var windowList: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowList) == .success,
              let elements = windowList as? [AXUIElement] else { return nil }

        let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute,
                          kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute, kAXParentAttribute] as CFArray
        var windows: [AccessibilityWindow] = []
        let windowElements = Set(elements)
        for element in elements {
            guard !Task.isCancelled else { return nil }
            AXUIElementSetMessagingTimeout(element, messagingTimeout)
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, attributes, [], &result) == .success,
                  let values = result as? [AnyObject], values.count == 7, let role = values[0] as? String else { return nil }
            let frame = accessibilityFrame(position: values[3], size: values[4])
            windows.append(AccessibilityWindow(role: role, subrole: values[1] as? String,
                                               title: values[2] as? String, frame: frame,
                                               isMinimized: values[5] as? Bool == true,
                                               hasWindowParent: CFGetTypeID(values[6]) == AXUIElementGetTypeID()
                                                   && windowElements.contains(values[6] as! AXUIElement)))
        }
        return windows
    }

    private nonisolated static func accessibilityFrame(position: CFTypeRef, size: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
              origin.x.isFinite, origin.y.isFinite, dimensions.width.isFinite, dimensions.height.isFinite,
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }

    private static func activeDisplayFrames() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }
        return displays.prefix(Int(count)).map(CGDisplayBounds)
    }

    private func startCaptures() {
        while activeCaptures < maximumConcurrentCaptures, !captureQueue.isEmpty {
            let key = captureQueue.removeFirst()
            guard let request = requests[key] else { continue }
            activeCaptures += 1
            requests[key]?.task = Task { [weak self, source = request.source, id = request.id] in
                let result: Result<CGImage, Error>
                do {
                    try Task.checkCancellation()
                    result = .success(try await source.capture(key.pixels))
                } catch {
                    result = .failure(error)
                }
                self?.finishCapture(key, id: id, result: result)
            }
        }
    }

    private func finishCapture(_ key: CaptureKey, id: UUID, result: Result<CGImage, Error>) {
        activeCaptures -= 1
        defer { startCaptures() }
        guard let request = requests[key], request.id == id else { return }
        requests.removeValue(forKey: key)
        if case let .success(image) = result {
            insertCache(image, for: key)
        }
        for waiter in request.waiters.values {
            waiter.resume(with: result)
        }
    }

    private func cancelWaiter(_ id: UUID, for key: CaptureKey) {
        guard let waiter = requests[key]?.waiters.removeValue(forKey: id) else { return }
        if requests[key]?.waiters.isEmpty == true {
            cancelCapture(key)
        }
        waiter.resume(throwing: CancellationError())
    }

    private func cancelCapture(_ key: CaptureKey) {
        guard let request = requests.removeValue(forKey: key) else { return }
        request.task?.cancel()
        if request.task == nil {
            captureQueue.removeAll { $0 == key }
        }
        // ScreenCaptureKit has no native cancellation hook. Its slot is released at completion.
        for waiter in request.waiters.values {
            waiter.resume(throwing: CancellationError())
        }
    }

    private func insertCache(_ image: CGImage, for key: CaptureKey) {
        let (bytes, overflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard !overflow, bytes <= maximumCacheBytes, cacheLifetime > .zero else { return }
        let now = clock.now
        removeExpiredCacheEntries(at: now)
        while cache.count >= 48 || bytes > maximumCacheBytes - cacheBytes {
            guard let leastRecent = cache.min(by: { $0.value.lastAccess < $1.value.lastAccess }) else { break }
            removeCacheEntry(leastRecent.key)
        }
        cache[key] = CacheEntry(image: image, bytes: bytes, expires: now.advanced(by: cacheLifetime), lastAccess: now)
        cacheBytes += bytes
        scheduleCacheExpiration()
    }

    private func removeExpiredCacheEntries(at now: ContinuousClock.Instant) {
        for (key, entry) in cache where entry.expires <= now {
            removeCacheEntry(key)
        }
    }

    private func removeCacheEntry(_ key: CaptureKey) {
        if let entry = cache.removeValue(forKey: key) {
            cacheBytes -= entry.bytes
        }
    }

    private func scheduleCacheExpiration() {
        guard cacheExpiration == nil, let deadline = cache.values.map(\.expires).min() else { return }
        // Release images while idle without requesting additional captures.
        cacheExpiration = Task { [weak self, clock] in
            do {
                try await clock.sleep(until: deadline)
                try Task.checkCancellation()
            } catch {
                return
            }
            guard let self else { return }
            cacheExpiration = nil
            removeExpiredCacheEntries(at: clock.now)
            scheduleCacheExpiration()
        }
    }

    private static func shareableSources() async throws -> [Source] {
        guard CGPreflightScreenCaptureAccess() else { throw WindowCaptureError.screenCapturePermissionRequired }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        return content.windows.compactMap { window in
            guard let owner = window.owningApplication else { return nil }
            let preview = PreviewWindow(id: window.windowID, pid: owner.processID, title: window.title ?? "", frame: window.frame)
            return Source(window: preview, layer: window.windowLayer, isOnScreen: window.isOnScreen,
                          bundleIdentifier: owner.bundleIdentifier) { pixels in
                guard CGPreflightScreenCaptureAccess() else { throw WindowCaptureError.screenCapturePermissionRequired }
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let configuration = SCStreamConfiguration()
                configuration.width = pixels.width
                configuration.height = pixels.height
                if pixels.usesDisplayResolution { configuration.captureResolution = .best }
                configuration.showsCursor = false
                configuration.ignoreShadowsSingleWindow = true
                configuration.ignoreGlobalClipSingleWindow = true
                configuration.scalesToFit = true
                if #available(macOS 14.2, *) {
                    configuration.includeChildWindows = false
                }
                return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            }
        }
    }
}
