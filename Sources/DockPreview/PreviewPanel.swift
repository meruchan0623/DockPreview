import AppKit
import QuartzCore

enum PreviewPanelGeometry {
    enum DockEdge: Equatable {
        case left, right, bottom
    }

    static let padding: CGFloat = 8
    static let spacing: CGFloat = 6
    static let labelHeight: CGFloat = 28

    static func closeDiameter(fontSize: CGFloat) -> CGFloat { fontSize + 11 }

    static func titleHeight(fontSize: CGFloat) -> CGFloat {
        max(labelHeight, closeDiameter(fontSize: fontSize) + 4)
    }
    private static let dockGap: CGFloat = 3

    struct Layout: Equatable {
        let frame: CGRect
        let edge: DockEdge
        let tileSize: CGSize
        let documentSize: CGSize
        let count: Int
        let labelHeight: CGFloat

        var horizontal: Bool { edge == .bottom }
        var stride: CGFloat { (horizontal ? tileSize.width : tileSize.height) + spacing }
        var imageSize: CGSize {
            CGSize(width: tileSize.width - 8, height: tileSize.height - labelHeight - 4)
        }

        func thumbnailPixelSize(backingScale: CGFloat) -> CGSize {
            CGSize(width: ceil(imageSize.width * backingScale), height: ceil(imageSize.height * backingScale))
        }

        func cardFrame(at index: Int) -> CGRect {
            let along = padding + CGFloat(index) * stride
            return CGRect(origin: horizontal ? CGPoint(x: along, y: padding) : CGPoint(x: padding, y: along), size: tileSize)
        }

        func candidateIndices(in viewport: CGRect) -> [Int] {
            guard count > 0, !viewport.isEmpty else { return [] }
            let viewportStart = horizontal ? viewport.minX : viewport.minY
            let viewportEnd = horizontal ? viewport.maxX : viewport.maxY
            let first = max(0, min(count - 1, Int(floor((viewportStart - padding) / stride))))
            let last = max(first, min(count - 1, Int(floor((viewportEnd - padding) / stride))))
            var indices = (first...last).filter { cardFrame(at: $0).intersects(viewport) }
            if first > 0 { indices.append(first - 1) }
            if last + 1 < count { indices.append(last + 1) }
            return indices
        }
    }

    struct Placement {
        let anchor: CGRect
        let available: CGRect
        let edge: DockEdge
        let screen: CGRect

        init(anchor: CGRect, screen: CGRect, visibleFrame: CGRect) {
            self.anchor = anchor
            self.screen = screen
            available = visibleFrame.intersection(screen)
            let bottom = max(0, anchor.minY - screen.minY)
            let left = max(0, anchor.minX - screen.minX)
            let right = max(0, screen.maxX - anchor.maxX)

            // A reserved Dock edge disambiguates icons near a corner. Auto-hide
            // leaves the visible frame unchanged, so fall back to icon proximity.
            let reservation: [DockEdge: CGFloat] = [
                .bottom: available.minY - screen.minY,
                .left: available.minX - screen.minX,
                .right: screen.maxX - available.maxX,
            ]
            if bottom < reservation[.bottom, default: 0] { edge = .bottom }
            else if left < reservation[.left, default: 0] { edge = .left }
            else if right < reservation[.right, default: 0] { edge = .right }
            else if bottom <= min(left, right) { edge = .bottom }
            else { edge = left <= right ? .left : .right }
        }

        var maximumSize: CGSize {
            switch edge {
            case .bottom:
                return CGSize(width: available.width, height: available.maxY - max(available.minY, anchor.maxY + dockGap))
            case .left:
                return CGSize(width: available.maxX - max(available.minX, anchor.maxX + dockGap), height: available.height)
            case .right:
                return CGSize(width: min(available.maxX, anchor.minX - dockGap) - available.minX, height: available.height)
            }
        }

        func frame(for size: CGSize) -> CGRect {
            let width = min(size.width, maximumSize.width)
            let height = min(size.height, maximumSize.height)
            let centerX = max(available.minX, min(anchor.midX - width / 2, available.maxX - width))
            let centerY = max(available.minY, min(anchor.midY - height / 2, available.maxY - height))
            let origin: CGPoint
            switch edge {
            case .bottom: origin = CGPoint(x: centerX, y: max(available.minY, anchor.maxY + dockGap))
            case .left: origin = CGPoint(x: max(available.minX, anchor.maxX + dockGap), y: centerY)
            case .right: origin = CGPoint(x: min(available.maxX, anchor.minX - dockGap) - width, y: centerY)
            }
            return CGRect(origin: origin, size: CGSize(width: width, height: height))
        }

        func entranceOrigin(for frame: CGRect, progress: CGFloat) -> CGPoint {
            let offset = 8 * progress
            switch edge {
            case .bottom: return CGPoint(x: frame.minX, y: max(screen.minY, frame.minY - offset))
            case .left: return CGPoint(x: max(screen.minX, frame.minX - offset), y: frame.minY)
            case .right: return CGPoint(x: min(screen.maxX - frame.width, frame.minX + offset), y: frame.minY)
            }
        }
    }

    static func screenIndex(for anchor: CGRect, screens: [CGRect]) -> Int? {
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        if let containing = screens.firstIndex(where: { $0.contains(center) }) { return containing }

        return screens.indices.min { lhs, rhs in
            let left = screens[lhs].intersection(anchor)
            let right = screens[rhs].intersection(anchor)
            let leftArea = left.isNull ? 0 : left.width * left.height
            let rightArea = right.isNull ? 0 : right.width * right.height
            if leftArea != rightArea { return leftArea > rightArea }
            return distance(center, to: screens[lhs]) < distance(center, to: screens[rhs])
        }
    }

    private static func distance(_ point: CGPoint, to frame: CGRect) -> CGFloat {
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return dx * dx + dy * dy
    }

    static func layout(count: Int, placement: Placement, scale: CGFloat, labelHeight: CGFloat = Self.labelHeight) -> Layout? {
        let limit = placement.maximumSize
        guard count > 0, scale.isFinite, scale > 0, limit.width >= 64, limit.height >= 64 else { return nil }

        let tileSize = CGSize(
            width: min(max(48, (208 * scale).rounded()), limit.width - 2 * padding),
            height: min(max(48, (152 * scale).rounded()), limit.height - 2 * padding)
        )
        let gaps = CGFloat(count - 1) * spacing + 2 * padding
        let horizontal = placement.edge == .bottom
        let documentSize = CGSize(
            width: horizontal ? CGFloat(count) * tileSize.width + gaps : tileSize.width + 2 * padding,
            height: horizontal ? tileSize.height + 2 * padding : CGFloat(count) * tileSize.height + gaps
        )
        return Layout(frame: placement.frame(for: documentSize), edge: placement.edge, tileSize: tileSize, documentSize: documentSize, count: count, labelHeight: labelHeight)
    }

    static func imageFrame(image: CGSize, in area: CGRect, mode: Preferences.DisplayMode) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        guard mode != .stretchFill else { return area }
        let widthScale = area.width / image.width
        let heightScale = area.height / image.height
        let scale = mode == .scaleFill ? max(widthScale, heightScale) : min(widthScale, heightScale)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        let x: CGFloat
        switch mode {
        case .scaleLeft: x = area.minX
        case .scaleRight: x = area.maxX - size.width
        case .scaleCenter, .scaleFill, .stretchFill: x = area.midX - size.width / 2
        }
        return CGRect(x: x, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }
}

@MainActor
final class PreviewPanel: NSObject {
    private struct CaptureKey: Equatable {
        let window: PreviewWindow
        let size: CGSize
    }

    private struct CaptureJob {
        let key: CaptureKey
        let generation: UUID
        let task: Task<Void, Never>
    }

    private struct ScrollAnchor {
        let id: CGWindowID
        let index: Int
        let offset: CGFloat
    }

    private let preferences: Preferences
    private let panel: FloatingPreviewPanel
    private let backdrop = NSVisualEffectView()
    private let scroll = PreviewScrollView()
    private let document = PreviewDocumentView()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let messageButton = PreviewActionButton(title: "", target: nil, action: nil)
    private let messageContent = NSView()
    private var messageAction: (() -> Void)?

    private var tiles: [CGWindowID: PreviewTile] = [:]
    private var windows: [PreviewWindow] = []
    private var targetPID: pid_t?
    private var generation = UUID()
    private var layout: PreviewPanelGeometry.Layout?
    private var backingScale: CGFloat = 1
    private var completed: [CGWindowID: CaptureKey] = [:]
    private var jobs: [UUID: CaptureJob] = [:]
    private var wanted: [CaptureKey] = []
    private var capture: ((PreviewWindow, CGSize) async -> CGImage?)?
    private var select: ((PreviewWindow) -> Void)?
    private var close: ((PreviewWindow) -> Void)?
    private var updatingLayout = false
    private var restingFrame = CGRect.zero
    private var placement: PreviewPanelGeometry.Placement?
    private var entranceProgress: CGFloat = 0
    private var motion: Task<Void, Never>?
    private var isSliding = false
    var onHoverGeometryChanged: (() -> Void)?

    // Keep the hover region anchored while the window rises from near the Dock.
    var frame: CGRect? { panel.isVisible ? restingFrame : nil }

    func contains(_ point: CGPoint) -> Bool {
        guard let frame else { return false }
        return frame.contains(point) || panel.frame.contains(point)
    }

    func isEventTarget(for event: NSEvent) -> Bool { event.window === panel }

    func windowUnderPointer(at point: CGPoint) -> PreviewWindow? {
        guard panel.isVisible, motion == nil, capture != nil,
              !scroll.isHidden, panel.frame.contains(point) else { return nil }
        let location = panel.convertPoint(fromScreen: point)
        guard scroll.documentVisibleRect.contains(document.convert(location, from: nil)),
              let button = scroll.hitTest(backdrop.convert(location, from: nil)) as? NSButton else { return nil }
        return window(for: button)
    }

    init(preferences: Preferences) {
        self.preferences = preferences
        panel = FloatingPreviewPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()
        configurePanel()
    }

    func show(
        windows: [PreviewWindow],
        target: DockTarget,
        onSelect: @escaping (PreviewWindow) -> Void,
        onClose: ((PreviewWindow) -> Void)? = nil,
        onThumbnail: @escaping (PreviewWindow, CGSize) async -> CGImage?
    ) {
        var seen = Set<CGWindowID>()
        let windows = windows.filter { target.contains($0) && seen.insert($0.id).inserted }
        guard let (screen, placement) = screenPlacement(for: target.frame),
              let nextLayout = PreviewPanelGeometry.layout(count: windows.count, placement: placement, scale: preferences.windowSizeScale,
                                                           labelHeight: PreviewPanelGeometry.titleHeight(fontSize: CGFloat(preferences.titleFontSize)))
        else {
            hide()
            return
        }

        let switchesTarget = targetPID != nil && targetPID != target.pid
        if targetPID != target.pid || layout == nil { clearPreviews() }
        let oldLayout = layout
        let needsLayout = oldLayout != nextLayout || self.windows != windows
        let anchor = needsLayout ? scrollAnchor() : nil

        targetPID = target.pid
        capture = onThumbnail
        select = onSelect
        close = onClose
        backingScale = screen.backingScaleFactor
        self.windows = windows
        layout = nextLayout
        messageContent.isHidden = true
        messageAction = nil
        scroll.isHidden = false
        panel.appearance = preferences.resolvedAppearance
        updateMaterialEdge(backingScale: screen.backingScaleFactor)
        updatingLayout = true
        setRestingFrame(nextLayout.frame, in: placement, switchesTarget: switchesTarget)
        if needsLayout { updateTiles(for: nextLayout, scrollAnchor: anchor) }
        updateTilePresentation(applicationName: target.applicationName)
        updatingLayout = false
        presentIfNeeded()
        refreshThumbnails()
        onHoverGeometryChanged?()
    }

    func showMessage(_ message: String, target: DockTarget, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        guard let (screen, placement) = screenPlacement(for: target.frame),
              placement.maximumSize.width >= 64, placement.maximumSize.height >= 40
        else {
            hide()
            return
        }

        let switchesTarget = targetPID != nil && targetPID != target.pid
        clearPreviews()
        targetPID = target.pid
        messageAction = action
        panel.appearance = preferences.resolvedAppearance
        updateMaterialEdge(backingScale: screen.backingScaleFactor)
        scroll.isHidden = true
        messageContent.isHidden = false
        messageLabel.stringValue = message
        messageButton.title = actionTitle ?? ""
        messageButton.isHidden = actionTitle == nil || action == nil

        let width = min(286, placement.maximumSize.width)
        let inset: CGFloat = 12
        let labelWidth = width - 2 * inset
        let labelSize = messageLabel.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: labelWidth, height: 10_000)) ?? messageLabel.fittingSize
        let buttonHeight: CGFloat = messageButton.isHidden ? 0 : 30
        let height = min(ceil(labelSize.height) + 2 * inset + buttonHeight, placement.maximumSize.height)
        let panelFrame = placement.frame(for: CGSize(width: width, height: height))
        setRestingFrame(panelFrame, in: placement, switchesTarget: switchesTarget)
        messageContent.frame = backdrop.bounds
        messageLabel.frame = CGRect(x: inset, y: inset + buttonHeight, width: labelWidth, height: max(0, height - 2 * inset - buttonHeight))
        messageButton.frame = CGRect(x: inset, y: inset, width: min(labelWidth, messageButton.fittingSize.width), height: 24)
        presentIfNeeded()
    }

    func hide() {
        stopMotion()
        panel.orderOut(nil)
        clearPreviews()
        messageAction = nil
    }

    func pauseThumbnailCaptures() {
        capture = nil
        wanted.removeAll()
        for job in jobs.values { job.task.cancel() }
        onHoverGeometryChanged?()
    }

    private func setRestingFrame(_ frame: CGRect, in placement: PreviewPanelGeometry.Placement, switchesTarget: Bool) {
        let previousDestination = restingFrame
        restingFrame = frame
        self.placement = placement
        if switchesTarget || (isSliding && previousDestination != frame) {
            // Rebase a rapid reversal on the position currently on screen.
            let previous = isSliding ? panel.frame : previousDestination
            stopMotion()
            let available = placement.available
            if panel.isVisible, previous.intersects(available),
               !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                var start = frame.origin
                if placement.edge == .bottom {
                    start.x = max(available.minX, min(previous.midX - frame.width / 2, available.maxX - frame.width))
                } else {
                    start.y = max(available.minY, min(previous.midY - frame.height / 2, available.maxY - frame.height))
                }
                if start != frame.origin {
                    isSliding = true
                    setPanelOrigin(start)
                    let distance = abs(frame.minX - start.x) + abs(frame.minY - start.y)
                    let duration = Duration.seconds(0.12 + 0.06 * min(1, distance / 220))
                    animate(for: duration) { preview, remaining in
                        preview.setPanelOrigin(CGPoint(
                            x: frame.minX + (start.x - frame.minX) * remaining,
                            y: frame.minY + (start.y - frame.minY) * remaining
                        ))
                    }
                    return
                }
            }
        }
        guard !isSliding else { return }
        applyEntrancePosition()
    }

    private func setPanelOrigin(_ origin: CGPoint) {
        var frame = restingFrame
        frame.origin = origin
        if panel.frame != frame { panel.setFrame(frame, display: false) }
    }

    private func stopMotion() {
        motion?.cancel()
        motion = nil
        isSliding = false
        entranceProgress = 0
        panel.alphaValue = 1
    }

    private func presentIfNeeded() {
        guard !panel.isVisible else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.orderFrontRegardless()
            return
        }

        let initialOpacity: CGFloat = 0.60
        entranceProgress = 1
        panel.alphaValue = initialOpacity
        applyEntrancePosition()
        panel.orderFrontRegardless()

        animate(for: .milliseconds(145)) { preview, remaining in
            preview.entranceProgress = remaining
            preview.panel.alphaValue = 1 - (1 - initialOpacity) * remaining
            preview.applyEntrancePosition()
        }
    }

    private func applyEntrancePosition() {
        setPanelOrigin(placement?.entranceOrigin(for: restingFrame, progress: entranceProgress) ?? restingFrame.origin)
    }

    private func animate(for duration: Duration, update: @escaping (PreviewPanel, CGFloat) -> Void) {
        let start = ContinuousClock.now
        motion = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                let fraction = min(1, start.duration(to: .now) / duration)
                let remaining = CGFloat(1 - fraction)
                update(self, remaining * remaining * remaining)
                if fraction == 1 {
                    motion = nil
                    isSliding = false
                    onHoverGeometryChanged?()
                    return
                }
            }
        }
    }

    private func configurePanel() {
        panel.title = "Dock Preview"
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.isReleasedWhenClosed = false

        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        let cornerRadius: CGFloat = 16
        let maskSize = 2 * cornerRadius + 1
        let mask = NSImage(size: CGSize(width: maskSize, height: maskSize), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        mask.resizingMode = .stretch
        // The window server draws the material separately from the view's layer.
        backdrop.maskImage = mask
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = cornerRadius
        backdrop.layer?.masksToBounds = true
        panel.contentView = backdrop

        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        backdrop.addSubview(scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        messageContent.autoresizingMask = [.width, .height]
        messageContent.isHidden = true
        messageLabel.font = .systemFont(ofSize: 13)
        messageLabel.maximumNumberOfLines = 0
        messageButton.bezelStyle = .rounded
        messageButton.target = self
        messageButton.action = #selector(performMessageAction)
        messageContent.addSubview(messageLabel)
        messageContent.addSubview(messageButton)
        backdrop.addSubview(messageContent)
    }

    private func updateMaterialEdge(backingScale: CGFloat) {
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            let edge = highContrast ? NSColor.labelColor.withAlphaComponent(0.40) : NSColor.white.withAlphaComponent(0.24)
            backdrop.layer?.borderColor = edge.cgColor
            backdrop.layer?.borderWidth = highContrast ? 1 : 1 / backingScale
        }
    }

    private func screenPlacement(for anchor: CGRect) -> (NSScreen, PreviewPanelGeometry.Placement)? {
        let screens = NSScreen.screens
        guard let index = PreviewPanelGeometry.screenIndex(for: anchor, screens: screens.map(\.frame)) else { return nil }
        let screen = screens[index]
        return (screen, .init(anchor: anchor, screen: screen.frame, visibleFrame: screen.visibleFrame))
    }

    private func scrollAnchor() -> ScrollAnchor? {
        guard let layout, !windows.isEmpty else { return nil }
        let viewport = scroll.contentView.bounds
        let offset = layout.horizontal ? viewport.minX : viewport.minY
        let index = max(0, min(windows.count - 1, Int(floor((offset - PreviewPanelGeometry.padding) / layout.stride))))
        return ScrollAnchor(id: windows[index].id, index: index, offset: offset - CGFloat(index) * layout.stride)
    }

    private func updateTiles(for layout: PreviewPanelGeometry.Layout, scrollAnchor: ScrollAnchor?) {
        let ids = Set(windows.map(\.id))
        for id in Array(tiles.keys) where !ids.contains(id) {
            tiles.removeValue(forKey: id)?.removeFromSuperview()
            completed.removeValue(forKey: id)
        }

        scroll.frame = backdrop.bounds
        scroll.horizontal = layout.horizontal
        scroll.hasHorizontalScroller = layout.horizontal && layout.documentSize.width > layout.frame.width
        scroll.hasVerticalScroller = !layout.horizontal && layout.documentSize.height > layout.frame.height
        document.frame = CGRect(origin: .zero, size: layout.documentSize)

        for (index, window) in windows.enumerated() {
            let tile: PreviewTile
            if let existing = tiles[window.id] {
                tile = existing
            } else {
                tile = PreviewTile(id: window.id, target: self,
                                   selectAction: #selector(openWindow(_:)), closeAction: #selector(closeWindow(_:)))
                tiles[window.id] = tile
                document.addSubview(tile)
            }
            tile.frame = layout.cardFrame(at: index)
        }
        var offset: CGFloat = 0
        if let scrollAnchor {
            let index = windows.firstIndex(where: { $0.id == scrollAnchor.id }) ?? min(scrollAnchor.index, windows.count - 1)
            offset = max(0, CGFloat(index) * layout.stride + scrollAnchor.offset)
        }
        let origin = layout.horizontal ? CGPoint(x: offset, y: 0) : CGPoint(x: 0, y: offset)
        let clip = scroll.contentView
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: origin, size: clip.bounds.size)).origin)
        scroll.reflectScrolledClipView(clip)
    }

    private func updateTilePresentation(applicationName: String?) {
        let fallback = DockWindowIdentity.nonemptyTitle(applicationName)
            ?? preferences.text("Untitled Window", "未命名窗口", traditionalChinese: "未命名視窗", japanese: "名称未設定のウインドウ")
        let closeLabel = preferences.text("Close Window", "关闭窗口", traditionalChinese: "關閉視窗", japanese: "ウインドウを閉じる")
        for window in windows {
            let title = DockWindowIdentity.nonemptyTitle(window.title) ?? fallback
            tiles[window.id]?.update(title: title, fontSize: preferences.titleFontSize, mode: preferences.displayMode,
                                     closeLabel: close == nil ? nil : closeLabel)
        }
        let buttons: [NSButton] = windows.compactMap { tiles[$0.id] }.flatMap(\.actionButtons)
        document.setAccessibilityChildren(buttons)
    }

    @objc private func scrolled() {
        if !updatingLayout {
            refreshThumbnails()
            onHoverGeometryChanged?()
        }
    }

    @objc private func openWindow(_ sender: NSButton) {
        guard let window = window(for: sender) else { return }
        select?(window)
    }

    @objc private func closeWindow(_ sender: NSButton) {
        guard let window = window(for: sender) else { return }
        close?(window)
    }

    private func window(for sender: NSButton) -> PreviewWindow? {
        guard let tile = sender.superview as? PreviewTile, tiles[tile.windowID] === tile else { return nil }
        return windows.first { $0.id == tile.windowID }
    }

    @objc private func performMessageAction() {
        messageAction?()
    }

    private func clearPreviews() {
        generation = UUID()
        pauseThumbnailCaptures()
        completed.removeAll()
        for tile in tiles.values { tile.removeFromSuperview() }
        tiles.removeAll()
        document.setAccessibilityChildren([])
        windows.removeAll()
        layout = nil
        targetPID = nil
        select = nil
        close = nil
    }

    private func refreshThumbnails() {
        guard let layout, panel.isVisible, capture != nil else { return }
        let size = layout.thumbnailPixelSize(backingScale: backingScale)
        wanted = layout.candidateIndices(in: scroll.documentVisibleRect).map { CaptureKey(window: windows[$0], size: size) }
        let wantedByID = Dictionary(uniqueKeysWithValues: wanted.map { ($0.window.id, $0) })
        for (id, key) in Array(completed) where wantedByID[id] != key {
            completed.removeValue(forKey: id)
            tiles[id]?.setThumbnail(nil)
        }
        for job in jobs.values where job.generation != generation || wantedByID[job.key.window.id] != job.key {
            job.task.cancel()
        }
        startCaptures()
    }

    private func startCaptures() {
        guard let capture else { return }
        for key in wanted where completed[key.window.id] != key {
            guard jobs.count < 2 else { return }
            guard !jobs.values.contains(where: { $0.generation == generation && $0.key == key }) else { continue }

            let token = UUID()
            let task = Task { [weak self] in
                let image = Task.isCancelled ? nil : await capture(key.window, key.size)
                self?.finishCapture(token, image: image, cancelled: Task.isCancelled)
            }
            jobs[token] = CaptureJob(key: key, generation: generation, task: task)
        }
    }

    private func finishCapture(_ token: UUID, image: CGImage?, cancelled: Bool) {
        guard let job = jobs.removeValue(forKey: token) else { return }
        if !cancelled, job.generation == generation, wanted.contains(job.key) {
            completed[job.key.window.id] = job.key
            tiles[job.key.window.id]?.setThumbnail(image)
        }
        startCaptures()
    }
}

private final class FloatingPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PreviewDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class PreviewScrollView: NSScrollView {
    var horizontal = false

    override func scrollWheel(with event: NSEvent) {
        guard horizontal, hasHorizontalScroller,
              abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
        else {
            super.scrollWheel(with: event)
            return
        }

        let wheelScale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 18
        let clip = contentView
        let proposed = clip.bounds.offsetBy(dx: -event.scrollingDeltaY * wheelScale, dy: 0)
        clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
        reflectScrolledClipView(clip)
    }
}

private final class PreviewActionButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == CGMouseButton.center.rawValue, let tile = superview as? PreviewTile {
            tile.closeFromMiddleClick()
        } else {
            super.otherMouseDown(with: event)
        }
    }
}

private final class PreviewTile: NSView {
    let windowID: CGWindowID
    private let thumbnail = PreviewImageView()
    private let caption = NSTextField(labelWithString: "")
    private let selectButton = PreviewActionButton(title: "", target: nil, action: nil)
    private let closeButton = PreviewActionButton(title: "", target: nil, action: nil)
    private let hoverSurface = CALayer()
    private var hoverArea: NSTrackingArea?
    private var hovered = false

    override var isFlipped: Bool { true }
    var actionButtons: [NSButton] { closeButton.isHidden ? [selectButton] : [selectButton, closeButton] }

    init(id: CGWindowID, target: AnyObject, selectAction: Selector, closeAction: Selector) {
        windowID = id
        super.init(frame: .zero)
        wantsLayer = true
        hoverSurface.cornerRadius = 10
        hoverSurface.cornerCurve = .continuous
        hoverSurface.opacity = 0
        layer?.insertSublayer(hoverSurface, at: 0)
        updateHoverColors()

        selectButton.setButtonType(.momentaryChange)
        selectButton.isBordered = false
        selectButton.target = target
        selectButton.action = selectAction

        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.setAccessibilityIdentifier("close-window")
        closeButton.target = target
        closeButton.action = closeAction
        closeButton.isHidden = true

        thumbnail.setAccessibilityElement(false)
        addSubview(thumbnail)
        caption.lineBreakMode = .byTruncatingMiddle
        caption.maximumNumberOfLines = 1
        caption.setAccessibilityElement(false)
        addSubview(caption)
        addSubview(selectButton)
        addSubview(closeButton)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverSurface.frame = bounds
        CATransaction.commit()
        let fontSize = caption.font?.pointSize ?? 13
        let titleHeight = PreviewPanelGeometry.titleHeight(fontSize: fontSize)
        let diameter = PreviewPanelGeometry.closeDiameter(fontSize: fontSize)
        thumbnail.frame = CGRect(x: 4, y: titleHeight, width: bounds.width - 8, height: bounds.height - titleHeight - 4)
        selectButton.frame = bounds
        closeButton.frame = CGRect(x: 4, y: (titleHeight - diameter) / 2, width: diameter, height: diameter)
        let captionHeight = ceil(caption.intrinsicContentSize.height)
        let captionY = floor((titleHeight - captionHeight) / 2)
        let captionX = closeButton.isHidden ? 8 : closeButton.frame.maxX + 2
        caption.frame = CGRect(x: captionX, y: captionY, width: max(0, bounds.width - 8 - captionX), height: captionHeight)
    }

    func update(title: String, fontSize: Int, mode: Preferences.DisplayMode, closeLabel: String?) {
        if caption.stringValue != title {
            caption.stringValue = title
            selectButton.toolTip = title
            selectButton.setAccessibilityLabel(title)
            needsLayout = true
        }
        if caption.font?.pointSize != CGFloat(fontSize) {
            let font = NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .medium)
            caption.font = font
            let diameter = PreviewPanelGeometry.closeDiameter(fontSize: font.pointSize)
            closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: diameter - 4, weight: .regular))
            needsLayout = true
        }
        if closeButton.isHidden != (closeLabel == nil) {
            closeButton.isHidden = closeLabel == nil
            needsLayout = true
        }
        closeButton.toolTip = closeLabel
        closeButton.setAccessibilityLabel(closeLabel.map { "\($0): \(title)" })
        thumbnail.mode = mode
    }

    func setThumbnail(_ image: CGImage?) {
        thumbnail.image = image.map { NSImage(cgImage: $0, size: .zero) }
    }

    func closeFromMiddleClick() {
        guard !closeButton.isHidden else { return }
        closeButton.performClick(nil)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        let local = convert(point, from: superview)
        if !closeButton.isHidden, closeButton.frame.contains(local) { return closeButton }
        return selectButton
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHoverColors()
    }

    private func setHovered(_ hovered: Bool) {
        guard self.hovered != hovered else { return }
        self.hovered = hovered
        let surface = hoverSurface
        let next: Float = hovered ? 1 : 0
        let previous = surface.presentation()?.opacity ?? surface.opacity

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.removeAnimation(forKey: "opacity")
        surface.opacity = next
        CATransaction.commit()

        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, previous != next else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = previous
        animation.toValue = next
        animation.duration = hovered ? 0.10 : 0.065
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        surface.add(animation, forKey: "opacity")
    }

    private func updateHoverColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let tint = NSColor.labelColor
            hoverSurface.backgroundColor = tint.withAlphaComponent(dark ? 0.09 : 0.055).cgColor
            hoverSurface.borderColor = tint.withAlphaComponent(highContrast ? 0.60 : (dark ? 0.20 : 0.13)).cgColor
            hoverSurface.borderWidth = highContrast ? 1.5 : 1
        }
    }
}

private final class PreviewImageView: NSView {
    var mode: Preferences.DisplayMode = .scaleCenter {
        didSet { if oldValue != mode { needsDisplay = true } }
    }
    var image: NSImage? {
        didSet { needsDisplay = true }
    }

    private let placeholder = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let outline = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        outline.addClip()

        if let image {
            let imageFrame = PreviewPanelGeometry.imageFrame(image: image.size, in: bounds, mode: mode)
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(in: imageFrame, from: .zero, operation: .sourceOver, fraction: 1)
        } else if let placeholder {
            let width = min(28, bounds.width * 0.4)
            let height = width * placeholder.size.height / placeholder.size.width
            let frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
            placeholder.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 0.35)
        }
    }
}
