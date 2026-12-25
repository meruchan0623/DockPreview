import AppKit

struct WindowPeekPlacement: Equatable {
    let frame: CGRect
    let imageFrame: CGRect
    let pixelSize: CGSize

    struct Display {
        let frame: CGRect
        let scale: CGFloat
    }

    init?(quartzFrame: CGRect, displays: [Display]) {
        guard let primary = displays.first, !quartzFrame.isEmpty, !quartzFrame.isInfinite,
              quartzFrame.origin.x.isFinite, quartzFrame.origin.y.isFinite,
              quartzFrame.width.isFinite, quartzFrame.height.isFinite else { return nil }
        let window = DockAccess.appKitFrame(quartzFrame, primaryTop: primary.frame.maxY)
        var best: (frame: CGRect, scale: CGFloat)?
        var bestArea: CGFloat = 0
        for display in displays {
            let visible = window.intersection(display.frame)
            guard !visible.isEmpty else { continue }
            let area = visible.width * visible.height
            if area > bestArea {
                best = (visible, display.scale)
                bestArea = area
            }
        }
        guard let best else { return nil }
        frame = best.frame
        imageFrame = window.offsetBy(dx: -frame.minX, dy: -frame.minY)
        pixelSize = CGSize(width: window.width * best.scale, height: window.height * best.scale)
    }
}

@MainActor
final class WindowPeek {
    private let capture: (PreviewWindow, CGSize) async throws -> CGImage
    private let onScreenFrame: (PreviewWindow) -> CGRect?
    private let hasPermission: () -> Bool
    private var candidate: PreviewWindow?
    private var requestID = UUID()
    private var task: Task<Void, Never>?
    private var panel: PeekPanel?

    init(
        capture: @escaping (PreviewWindow, CGSize) async throws -> CGImage,
        onScreenFrame: @escaping (PreviewWindow) -> CGRect? = WindowPeek.liveFrame,
        hasPermission: @escaping () -> Bool = CGPreflightScreenCaptureAccess
    ) {
        self.capture = capture
        self.onScreenFrame = onScreenFrame
        self.hasPermission = hasPermission
    }

    func update(_ window: PreviewWindow?, isCurrent: @escaping (PreviewWindow) -> Bool) {
        guard candidate != window else { return }
        clear()
        guard let window else { return }
        candidate = window
        let requestID = self.requestID
        task = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let self, self.requestID == requestID else { return }
            defer {
                if self.requestID == requestID { task = nil }
            }

            guard isCurrent(window), hasPermission(),
                  let bounds = onScreenFrame(window), PreviewWindow.framesMatch(bounds, window.frame),
                  let placement = WindowPeekPlacement(quartzFrame: bounds, displays: NSScreen.screens.map {
                      .init(frame: $0.frame, scale: $0.backingScaleFactor)
                  }) else { return }
            guard let image = try? await capture(window, placement.pixelSize),
                  !Task.isCancelled, self.requestID == requestID, isCurrent(window),
                  hasPermission(), onScreenFrame(window) == bounds else { return }
            let panel = self.panel ?? PeekPanel()
            self.panel = panel
            panel.show(image, at: placement)
        }
    }

    func clear() {
        guard candidate != nil else { return }
        requestID = UUID()
        task?.cancel()
        task = nil
        candidate = nil
        panel?.hideImage()
    }

    private nonisolated static func liveFrame(_ window: PreviewWindow) -> CGRect? {
        // Use the current screen list even when the screenshot source is still cached.
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
              let entry = windows.first(where: {
                  ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == window.id
                      && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == window.pid
              }),
              let bounds = entry[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds as CFDictionary)
    }
}

private final class PeekPanel: NSPanel {
    private let imageView = NSImageView()

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = "Dock Window Peek"
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isMovable = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        isReleasedWhenClosed = false

        let clip = NSView()
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        imageView.imageScaling = .scaleAxesIndependently
        clip.addSubview(imageView)
        contentView = clip
    }

    func show(_ image: CGImage, at placement: WindowPeekPlacement) {
        setFrame(placement.frame, display: false)
        imageView.frame = placement.imageFrame
        let snapshot = NSImage(cgImage: image, size: placement.imageFrame.size)
        snapshot.cacheMode = .never
        imageView.image = snapshot
        orderFrontRegardless()
    }

    func hideImage() {
        orderOut(nil)
        imageView.image = nil
    }
}
