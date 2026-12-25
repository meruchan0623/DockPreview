import ApplicationServices
import CoreGraphics
import Foundation
import Testing
@testable import DockPreview

@Suite
struct WindowCaptureTests {
    @Test @MainActor
    func testPeekUsesDisplayPixelsAndRejectsOffscreenSources() async throws {
        let stub = CaptureStub()
        let frame = CGRect(x: 30, y: 45, width: 1800, height: 900)
        let visible = stub.addWindow(id: 1, frame: frame)
        let minimized = stub.addWindow(id: 2, title: "Minimized", isOnScreen: false)
        let capture = stub.engine(cacheBytes: 32 * 1024 * 1024)
        let size = CGSize(width: 3600, height: 1800)
        _ = try await capture.windows(for: visible.pid)

        let thumbnail = try await capture.thumbnail(for: visible, size: size)
        let peek = try await capture.peekImage(for: visible, size: size)
        let repeated = try await capture.peekImage(for: visible, size: size)
        #expect(thumbnail.width == 1024 && thumbnail.height == 512)
        #expect(peek.width == 3600 && peek.height == 1800)
        #expect(peek === repeated)
        await #expect(throws: WindowCaptureError.windowUnavailable) {
            _ = try await capture.peekImage(for: minimized, size: size)
        }
        #expect(stub.started == [visible, visible])
    }

    @Test @MainActor
    func testListsOnlyUsableWindowsForSelectedApplication() async throws {
        let stub = CaptureStub()
        let one = stub.addWindow(id: 1, pid: 101, title: "", frame: CGRect(x: -30, y: 25, width: 800, height: 400))
        _ = stub.addWindow(id: 1, pid: 101, title: "Duplicate")
        _ = stub.addWindow(id: kCGNullWindowID, pid: 101)
        _ = stub.addWindow(id: 2, pid: 101, layer: 3)
        _ = stub.addWindow(id: 3, pid: 101, frame: CGRect(x: 0, y: 0, width: 5, height: 5))
        _ = stub.addWindow(id: 5, pid: 102)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        _ = stub.addWindow(id: 6, pid: ownPID)
        let capture = stub.engine()

        let windows = try await capture.windows(for: one.pid)
        let ownWindows = try await capture.windows(for: ownPID)

        #expect(windows == [one])
        #expect(ownWindows.isEmpty)
        #expect(stub.enumerations == 1)
    }

    @Test @MainActor
    func testAXFiltersMenuSurfacesAndUtilityWindowsWhilePreservingUntitledAndMinimizedWindows() async throws {
        let stub = CaptureStub()
        let red = stub.addWindow(id: 1, title: "Same title", frame: CGRect(x: 120, y: 373, width: 390, height: 277))
        let untitled = stub.addWindow(id: 2, title: "", frame: CGRect(x: 640, y: 373, width: 390, height: 277))
        let utility = stub.addWindow(id: 3, title: red.title, frame: CGRect(x: 80, y: 45, width: 250, height: 120))
        let minimized = stub.addWindow(id: 4, title: "Minimized", isOnScreen: false)
        _ = stub.addWindow(id: 5, title: "Repeated", isOnScreen: false)
        _ = stub.addWindow(id: 6, title: "Repeated", isOnScreen: false)
        let menu = stub.addWindow(id: 7, title: "", frame: CGRect(x: 0, y: 0, width: 1920, height: 30))
        _ = stub.addWindow(id: 8, title: "", frame: CGRect(x: -1512, y: 98, width: 1512, height: 33))
        stub.axWindows = [
            .init(role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: red.title, frame: red.frame, isMinimized: false),
            .init(role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: nil, frame: untitled.frame, isMinimized: false),
            .init(role: kAXWindowRole, subrole: kAXFloatingWindowSubrole, title: red.title, frame: utility.frame, isMinimized: false),
            .init(role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: minimized.title, frame: nil, isMinimized: true),
            .init(role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: "Repeated", frame: nil, isMinimized: true),
            .init(role: kAXMenuBarRole, subrole: nil, title: nil, frame: menu.frame, isMinimized: false)
        ]

        let windows = try await stub.engine().windows(for: red.pid)
        #expect(windows == [red, untitled, minimized])
    }

    @Test @MainActor
    func testDownloadBubbleAndAXChildAreExcludedWhileIndependentWindowsRemain() async throws {
        let stub = CaptureStub()
        let browser = "com.microsoft.edgemac"
        let host = stub.addWindow(id: 1, bundleIdentifier: browser)
        let inset = CGRect(x: 450, y: 50, width: 320, height: 300)
        let bubble = stub.addWindow(id: 2, title: "最近的下载记录", bundleIdentifier: browser, frame: inset)
        let child = stub.addWindow(id: 3, frame: inset.offsetBy(dx: -100, dy: 0))
        let document = stub.addWindow(id: 4, frame: inset.offsetBy(dx: -200, dy: 0))
        let standalone = stub.addWindow(id: 5, title: bubble.title, bundleIdentifier: browser,
                                        frame: inset.offsetBy(dx: 800, dy: 0))
        let engine = stub.engine()
        #expect(try await engine.windows(for: host.pid) == [host, child, document, standalone])
        stub.axWindows = [host, bubble, child, document, standalone].map {
            .init(role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: $0.title,
                  frame: $0.frame, isMinimized: false, hasWindowParent: $0 == child)
        }
        #expect(try await engine.windows(for: host.pid) == [host, document, standalone])
    }

    @Test @MainActor
    func testDifferentWindowTitlesCanMatchUniqueIdenticalBounds() async throws {
        let stub = CaptureStub()
        let edge = stub.addWindow(id: 1, title: "New tab", isOnScreen: false, frame: CGRect(x: 0, y: 30, width: 1920, height: 984))
        let overlap = stub.addWindow(id: 2, title: "Other window", frame: CGRect(x: 120, y: 373, width: 390, height: 277))
        _ = stub.addWindow(id: 3, title: "Overlapping surface", frame: overlap.frame)
        let utility = stub.addWindow(id: 4, title: "Tools", frame: CGRect(x: 80, y: 45, width: 250, height: 120))
        stub.axWindows = [
            .init(role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: "New tab - Microsoft Edge", frame: edge.frame, isMinimized: true),
            .init(role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: "Other window - App", frame: overlap.frame, isMinimized: false),
            .init(role: kAXWindowRole, subrole: kAXFloatingWindowSubrole, title: "Tools - App", frame: utility.frame, isMinimized: false)
        ]

        let windows = try await stub.engine().windows(for: edge.pid)
        #expect(windows == [edge])
    }

    @Test @MainActor
    func testNestedDockAppUsesOnlyItsMatchedHostWindow() async throws {
        let stub = CaptureStub()
        let host: pid_t = 201
        let helper: pid_t = 202
        let mirror: pid_t = 203
        let secondary = stub.addWindow(id: 1, pid: host, title: "Secondary")
        let primary = stub.addWindow(id: 2, pid: host, title: "Main", frame: secondary.frame.offsetBy(dx: 80, dy: 0))
        _ = stub.addWindow(id: 3, pid: mirror, title: "", isOnScreen: false, frame: secondary.frame)
        _ = stub.addWindow(id: 4, pid: 204, title: "", isOnScreen: false, frame: primary.frame)
        stub.axWindows = [secondary, primary].map {
            .init(role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: $0.title, frame: $0.frame, isMinimized: false)
        }

        let engine = stub.engine()
        let proxy = WindowCapture.WindowProxy(ownerPID: host, mirrorPIDs: [helper, mirror])
        #expect(try await engine.windows(for: helper, proxy: proxy) == [secondary])
        _ = try await engine.thumbnail(for: secondary, size: Self.previewSize)
        #expect(stub.started == [secondary])

        _ = stub.addWindow(id: 5, pid: host, title: "Other host window", frame: secondary.frame)
        #expect(try await engine.windows(for: helper, proxy: proxy).isEmpty)
    }

    @Test @MainActor
    func testUnavailableAXFallsBackToExcludingOnlyUntitledDisplayTopStrips() async throws {
        let stub = CaptureStub()
        stub.screens = [CGRect(x: 0, y: 0, width: 1920, height: 1080),
                        CGRect(x: 1920, y: 0, width: 1920, height: 1080),
                        CGRect(x: -1512, y: 98, width: 1512, height: 982)]
        for (index, screen) in stub.screens.enumerated() {
            for surface in 0..<4 {
                _ = stub.addWindow(id: CGWindowID(10 + index * 4 + surface), title: "",
                                   frame: CGRect(x: screen.minX, y: screen.minY, width: screen.width,
                                                 height: index == 2 ? 33 : 30))
            }
        }
        let untitled = stub.addWindow(id: 1, title: "", frame: CGRect(x: 120, y: 373, width: 390, height: 277))
        let shortWindow = stub.addWindow(id: 2, title: "", frame: CGRect(x: 0, y: 50, width: 1920, height: 30))
        let namedWindow = stub.addWindow(id: 3, frame: CGRect(x: 0, y: 0, width: 1920, height: 30))

        let windows = try await stub.engine().windows(for: untitled.pid)
        #expect(windows == [untitled, shortWindow, namedWindow])
    }

    @Test @MainActor
    func testDeniedPermissionDoesNotEnumerateOrCaptureAndClearsCache() async throws {
        let stub = CaptureStub()
        let window = stub.addWindow(id: 1)
        let capture = stub.engine()
        stub.authorized = false

        do {
            _ = try await capture.windows(for: window.pid)
            Issue.record("Expected enumeration to require permission")
        } catch WindowCaptureError.screenCapturePermissionRequired {}
        #expect(stub.enumerations == 0)

        stub.authorized = true
        _ = try await capture.windows(for: window.pid)
        _ = try await capture.thumbnail(for: window, size: Self.previewSize)
        stub.authorized = false
        do {
            _ = try await capture.thumbnail(for: window, size: Self.previewSize)
            Issue.record("Expected cached images to require permission")
        } catch WindowCaptureError.screenCapturePermissionRequired {}
        #expect(stub.started.count == 1)

        stub.authorized = true
        _ = try await capture.windows(for: window.pid)
        _ = try await capture.thumbnail(for: window, size: Self.previewSize)
        #expect(stub.started.count == 2)
    }

    @Test @MainActor
    func testCacheReusesFittedPixelSizeAndExpiresAcrossSelections() async throws {
        let stub = CaptureStub()
        let window = stub.addWindow(id: 1)
        let capture = stub.engine(lifetime: .milliseconds(300))
        _ = try await capture.windows(for: window.pid)
        let image = try await capture.thumbnail(for: window, size: Self.previewSize)
        #expect(image.width == 120)
        #expect(image.height == 60)

        capture.reset()
        _ = try await capture.windows(for: window.pid)
        let reused = try await capture.thumbnail(for: window, size: CGSize(width: 120, height: 240))
        #expect(reused === image)
        #expect(stub.started.count == 1)

        let larger = try await capture.thumbnail(for: window, size: CGSize(width: 160, height: 120))
        #expect(larger.width == 160)
        #expect(stub.started.count == 2)

        try await Task.sleep(for: .milliseconds(320))
        let refreshed = try await capture.thumbnail(for: window, size: Self.previewSize)
        #expect(!(refreshed === image))
        #expect(stub.started.count == 3)
    }

    @Test @MainActor
    func testCacheEvictsLeastRecentlyUsedImageWithinByteBudget() async throws {
        let stub = CaptureStub()
        let windows = (1...3).map { stub.addWindow(id: CGWindowID($0)) }
        let imageCost = 120 * 60 * 4
        let capture = stub.engine(cacheBytes: 2 * imageCost)
        _ = try await capture.windows(for: windows[0].pid)
        for index in [0, 1, 0, 2, 0, 1] {
            _ = try await capture.thumbnail(for: windows[index], size: Self.previewSize)
        }
        #expect(stub.started.map(\.id) == [1, 2, 3, 2])
    }

    @Test @MainActor
    func testDeduplicatesWaitersAndBoundsNativeCaptureConcurrency() async throws {
        let stub = CaptureStub()
        stub.suspendCaptures = true
        let windows = (1...3).map { stub.addWindow(id: CGWindowID($0)) }
        let capture = stub.engine(concurrency: 2)
        _ = try await capture.windows(for: windows[0].pid)
        let first = Task { try await capture.thumbnail(for: windows[0], size: Self.previewSize) }
        try await stub.waitForStarts(1)
        var duplicateRequested = false
        let duplicate = Task {
            duplicateRequested = true
            return try await capture.thumbnail(for: windows[0], size: Self.previewSize)
        }
        try await stub.waitUntil("Duplicate request did not run") { duplicateRequested }
        let second = Task { try await capture.thumbnail(for: windows[1], size: Self.previewSize) }
        let third = Task { try await capture.thumbnail(for: windows[2], size: Self.previewSize) }
        try await stub.waitForStarts(2)
        #expect(stub.started.filter { $0.id == 1 }.count == 1)
        first.cancel()
        await assertCancellation(first)
        #expect(stub.started.count == 2)

        stub.complete(id: 1)
        _ = try await duplicate.value
        try await stub.waitForStarts(3)
        #expect(stub.maximumActive == 2)
        #expect(stub.started.map(\.id).sorted() == [1, 2, 3])

        stub.complete(id: 2)
        stub.complete(id: 3)
        _ = try await second.value
        _ = try await third.value
    }

    @Test @MainActor
    func testSwitchingApplicationsDiscardsOldCaptureWithoutExceedingLimit() async throws {
        let stub = CaptureStub()
        stub.suspendCaptures = true
        let oldWindow = stub.addWindow(id: 1, pid: 101)
        let newWindow = stub.addWindow(id: 1, pid: 102)
        let queuedOldWindow = stub.addWindow(id: 2, pid: 101)
        let capture = stub.engine(concurrency: 1)
        _ = try await capture.windows(for: oldWindow.pid)
        let old = Task { try await capture.thumbnail(for: oldWindow, size: Self.previewSize) }
        try await stub.waitForStarts(1)
        var pendingRequested = false
        let queued = Task {
            pendingRequested = true
            return try await capture.thumbnail(for: queuedOldWindow, size: Self.previewSize)
        }
        try await stub.waitUntil("Queued request did not run") { pendingRequested }

        let selection = try await capture.windows(for: newWindow.pid)
        #expect(selection == [newWindow])
        await assertCancellation(old)
        await assertCancellation(queued)
        let fresh = Task { try await capture.thumbnail(for: newWindow, size: Self.previewSize) }
        stub.complete(id: oldWindow.id)
        try await stub.waitForStarts(2)
        #expect(stub.started.map(\.pid) == [oldWindow.pid, newWindow.pid])
        stub.complete(id: newWindow.id)
        _ = try await fresh.value

        _ = try await capture.windows(for: oldWindow.pid)
        let returnToOld = Task { try await capture.thumbnail(for: oldWindow, size: Self.previewSize) }
        try await stub.waitForStarts(3)
        #expect(stub.maximumActive == 1)
        stub.complete(id: oldWindow.id)
        _ = try await returnToOld.value
    }

    @Test @MainActor
    func testApplicationSwitchCoalescesWindowEnumeration() async throws {
        let stub = CaptureStub()
        stub.suspendEnumeration = true
        let oldWindow = stub.addWindow(id: 1, pid: 101)
        let newWindow = stub.addWindow(id: 2, pid: 102)
        let capture = stub.engine()

        let old = Task { try await capture.windows(for: oldWindow.pid) }
        try await stub.waitUntil("Enumeration did not start") { stub.enumerations == 1 }
        let new = Task { try await capture.windows(for: newWindow.pid) }
        await assertCancellation(old)

        stub.completeEnumeration()
        let windows = try await new.value
        #expect(windows == [newWindow])
        #expect(stub.enumerations == 1)
    }

    @Test @MainActor
    func testNewApplicationGetsFreshWindowsWhileOldAXLookupIsStillBlocked() async throws {
        let stub = CaptureStub()
        let oldWindow = stub.addWindow(id: 1, pid: 101)
        stub.holdAccessibilityLookupFor = oldWindow.pid
        let capture = stub.engine()
        let old = Task { try await capture.windows(for: oldWindow.pid) }
        defer { stub.completeAccessibilityLookup() }
        try await stub.waitUntil("Old AX read did not block") { stub.hasBlockedAccessibilityLookup }

        let newWindow = stub.addWindow(id: 2, pid: 102)
        var newWindows: [PreviewWindow]?
        let new = Task {
            newWindows = try await capture.windows(for: newWindow.pid)
        }
        defer { new.cancel() }
        try await stub.waitUntil("The new application waited for stale AX IPC") { newWindows != nil }
        try await new.value
        await assertCancellation(old)

        #expect(stub.hasBlockedAccessibilityLookup)
        #expect(stub.enumerations == 2)
        #expect(newWindows == [newWindow])
    }

    @MainActor
    private func assertCancellation<Value: Sendable>(_ task: Task<Value, Error>, sourceLocation: SourceLocation = #_sourceLocation) async {
        do {
            _ = try await task.value
            Issue.record("Expected cancellation", sourceLocation: sourceLocation)
        } catch is CancellationError {
        } catch {
            Issue.record("Unexpected error: \(error)", sourceLocation: sourceLocation)
        }
    }

    private static let previewSize = CGSize(width: 120, height: 120)
}

@MainActor
private final class CaptureStub {
    private struct PendingCapture {
        let id: CGWindowID
        let size: WindowCapture.PixelSize
        let continuation: CheckedContinuation<CGImage, Error>
    }

    var authorized = true
    var suspendCaptures = false
    var suspendEnumeration = false
    var axWindows: [WindowCapture.AccessibilityWindow]?
    var screens: [CGRect] = []
    var holdAccessibilityLookupFor: pid_t?
    var hasBlockedAccessibilityLookup: Bool { pendingAccessibilityLookup != nil }
    private(set) var enumerations = 0
    private(set) var started: [PreviewWindow] = []
    private(set) var maximumActive = 0
    private var sources: [WindowCapture.Source] = []
    private var pending: [PendingCapture] = []
    private var pendingEnumeration: CheckedContinuation<[WindowCapture.Source], Error>?
    private var pendingAccessibilityLookup: CheckedContinuation<[WindowCapture.AccessibilityWindow]?, Never>?

    func addWindow(
        id: CGWindowID, pid: pid_t = 101, title: String = "Window", layer: Int = 0, isOnScreen: Bool = true,
        bundleIdentifier: String? = nil, frame: CGRect = CGRect(x: 0, y: 0, width: 800, height: 400)
    ) -> PreviewWindow {
        let window = PreviewWindow(id: id, pid: pid, title: title, frame: frame)
        sources.append(.init(window: window, layer: layer, isOnScreen: isOnScreen, bundleIdentifier: bundleIdentifier) { [unowned self] size in
            started.append(window)
            if !suspendCaptures {
                return Self.image(size)
            }
            return try await withCheckedThrowingContinuation { continuation in
                pending.append(PendingCapture(id: window.id, size: size, continuation: continuation))
                maximumActive = max(maximumActive, pending.count)
            }
        })
        return window
    }

    func engine(concurrency: Int = 2, cacheBytes: Int = 24 * 1024 * 1024, lifetime: Duration = .seconds(2)) -> WindowCapture {
        WindowCapture(hasPermission: { self.authorized }, loadSources: {
            self.enumerations += 1
            if self.suspendEnumeration {
                return try await withCheckedThrowingContinuation { self.pendingEnumeration = $0 }
            }
            return self.sources
        }, loadAccessibilityWindows: { pid in
            if self.holdAccessibilityLookupFor == pid {
                return await withCheckedContinuation { self.pendingAccessibilityLookup = $0 }
            }
            return self.axWindows
        }, displayFrames: { self.screens },
           maximumConcurrentCaptures: concurrency, maximumCacheBytes: cacheBytes, cacheLifetime: lifetime)
    }

    func waitForStarts(_ count: Int) async throws {
        try await waitUntil("Expected \(count) captures to start") { started.count >= count }
    }

    func waitUntil(_ failure: Comment, _ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !predicate() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(predicate(), failure)
    }

    func completeEnumeration() {
        let continuation = pendingEnumeration
        pendingEnumeration = nil
        continuation?.resume(returning: sources)
    }

    func completeAccessibilityLookup() {
        let continuation = pendingAccessibilityLookup
        pendingAccessibilityLookup = nil
        continuation?.resume(returning: axWindows)
    }

    func complete(id: CGWindowID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else {
            Issue.record("No pending capture for window \(id)")
            return
        }
        let capture = pending.remove(at: index)
        capture.continuation.resume(returning: Self.image(capture.size))
    }

    private static func image(_ size: WindowCapture.PixelSize) -> CGImage {
        let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                bytesPerRow: size.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }
}
