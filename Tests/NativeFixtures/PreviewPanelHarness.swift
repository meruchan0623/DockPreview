import AppKit

@main
struct PanelHarness {
    @MainActor static func main() {
        guard CGSessionCopyCurrentDictionary() != nil else {
            fputs("FAIL: the native panel test requires a logged-in macOS graphical session.\n", stderr)
            exit(EXIT_FAILURE)
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await verify(application)
                exit(EXIT_SUCCESS)
            } catch {
                print("FAIL: \(error)")
                exit(EXIT_FAILURE)
            }
        }
        application.run()
    }

    enum Failure: Error { case check(String) }

    @MainActor static func require(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
        if !condition() { throw Failure.check(reason) }
    }

    @MainActor static func wait(_ reason: String, condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Failure.check(reason)
    }

    @MainActor static func viewBitmap(_ view: NSView) -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    static func picture(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, detailed: Bool = false) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 320, height: 192, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: r, green: g, blue: b, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 192))
        if detailed {
            context.setFillColor(red: 0.98, green: 0.98, blue: 0.99, alpha: 1)
            context.fill(CGRect(x: 0, y: 166, width: 320, height: 26))
            for (index, color) in [(0.91, 0.36, 0.35), (0.95, 0.70, 0.23), (0.35, 0.73, 0.41)].enumerated() {
                context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
                context.fillEllipse(in: CGRect(x: 10 + index * 12, y: 175, width: 7, height: 7))
            }
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.30)
            for index in 0..<6 {
                context.fill(CGRect(x: 22, y: 138 - index * 16, width: 206 - ((index + 1) % 4) * 33, height: 4))
            }
            context.fill(CGRect(x: 22, y: 15, width: 90, height: 14))
        }
        return context.makeImage()!
    }

    @MainActor static func verify(_ app: NSApplication) async throws {
        guard let screen = NSScreen.screens.first else { throw Failure.check("No WindowServer screen") }
        let anchor = CGRect(x: screen.frame.midX - 28, y: screen.frame.minY + 2, width: 56, height: 54)
        let oldTarget = DockTarget(pid: 501, frame: anchor)
        let newTarget = DockTarget(pid: 502, frame: anchor)
        func windows(pid: pid_t, count: Int = 1, names: [String] = []) -> [PreviewWindow] {
            (0..<count).map { index in
                PreviewWindow(id: CGWindowID(index + 1), pid: pid, title: index < names.count ? names[index] : "Window \(index + 1)", frame: CGRect(x: 0, y: 0, width: 800, height: 480))
            }
        }
        let preferences = Preferences(defaults: UserDefaults(suiteName: "DockPreview.PanelHarness.\(getpid())")!)
        let preview = PreviewPanel(preferences: preferences)
        let frontmostBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var messageClicked = false
        preview.showMessage("Loading window previews…", target: oldTarget, actionTitle: "Open Settings") { messageClicked = true }
        guard let floating = app.windows.first(where: { $0.title == "Dock Preview" }),
              let content = floating.contentView,
              let scroll = content.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView,
              let document = scroll.documentView
        else { throw Failure.check("Preview hierarchy unavailable") }
        try require(preview.frame != nil && floating.isVisible, "Loading panel failed to appear")
        try require(!floating.canBecomeKey && !floating.isKeyWindow, "Preview stole key status")
        try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontmostBefore, "Preview changed foreground app")
        let messageButton = content.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.last
        messageButton?.performClick(nil)
        try require(messageClicked, "Message button did not invoke action")
        try require(content.subviews.allSatisfy { !($0 is NSButton) }, "Message panel contains a window close button")

        var oldRelease: CheckedContinuation<Void, Never>?
        var newRelease: CheckedContinuation<Void, Never>?
        let oldImage = picture(0.05, 0.75, 0.1)
        let newImage = picture(0.8, 0.02, 0.07)
        preview.show(windows: windows(pid: oldTarget.pid), target: oldTarget, onSelect: { _ in }) { _, _ in
            await withCheckedContinuation { oldRelease = $0 }
            return oldImage
        }
        try await wait("First visible tile did not request a thumbnail") { oldRelease != nil }
        try require(!scroll.isHidden && document.subviews.count == 1, "Loading panel did not expand into one tile")
        preview.show(windows: windows(pid: newTarget.pid), target: newTarget, onSelect: { _ in }) { _, _ in
            await withCheckedContinuation { newRelease = $0 }
            return newImage
        }
        try await wait("New window thumbnail did not start") { newRelease != nil }
        oldRelease?.resume()
        try await Task.sleep(for: .milliseconds(150))
        guard let newTile = document.subviews.first,
              let newImageView = newTile.subviews.first,
              let placeholder = viewBitmap(newImageView),
              let placeholderColor = placeholder.colorAt(x: placeholder.pixelsWide / 2 + 42, y: placeholder.pixelsHigh / 2)?.usingColorSpace(.sRGB)
        else { throw Failure.check("Could not inspect preview after the old capture returned") }
        try require(placeholderColor.greenComponent < placeholderColor.redComponent + 0.15, "Late green thumbnail crossed target boundaries")
        newRelease?.resume()
        try await wait("New red thumbnail did not render") {
            guard let rep = viewBitmap(newImageView),
                  let color = rep.colorAt(x: rep.pixelsWide / 2 + 42, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent > 0.65 && color.greenComponent < 0.15
        }
        print("PASS: loading, nonactivating panel, message callback and late thumbnail isolation")

        var requests: [CGWindowID] = []
        var active = 0
        var peak = 0
        var selected: CGWindowID?
        var closed: CGWindowID?
        let selectedIndex = 45
        let longTitle = "An especially long window title that uses the entire title row"
        let many = windows(pid: oldTarget.pid, count: 120, names: Array(repeating: "", count: selectedIndex) + [longTitle])
        let placement = PreviewPanelGeometry.Placement(anchor: anchor, screen: screen.frame, visibleFrame: screen.visibleFrame)
        guard let layout = PreviewPanelGeometry.layout(count: many.count, placement: placement, scale: preferences.windowSizeScale) else {
            throw Failure.check("The graphical session has insufficient room for a preview")
        }
        let capture: (PreviewWindow, CGSize) async -> CGImage? = { window, _ in
            active += 1
            peak = max(peak, active)
            defer { active -= 1 }
            requests.append(window.id)
            try? await Task.sleep(for: .milliseconds(15))
            return newImage
        }
        preview.show(windows: many, target: oldTarget, onSelect: { selected = $0.id }, onClose: { closed = $0.id }, onThumbnail: capture)
        let initialCandidates = Set(layout.candidateIndices(in: scroll.documentVisibleRect).map { many[$0].id })
        try require(!initialCandidates.isEmpty && initialCandidates.count < many.count, "Initial viewport did not constrain thumbnails")
        try await wait("Initial visible range did not settle") {
            requests.count >= initialCandidates.count && active == 0
        }
        try require(Set(requests) == initialCandidates && requests.count == initialCandidates.count, "Initial requests escaped visible range or repeated: \(requests)")
        let initial = requests
        preview.show(windows: many, target: oldTarget, onSelect: { selected = $0.id }, onClose: { closed = $0.id }, onThumbnail: capture)
        try await Task.sleep(for: .milliseconds(100))
        try require(initial == requests, "Repeated rendering recaptured unchanged thumbnails")

        let clip = scroll.contentView
        let card = layout.cardFrame(at: selectedIndex)
        let origin = layout.horizontal ? CGPoint(x: card.minX, y: 0) : CGPoint(x: 0, y: card.minY)
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
        let scrolledCandidates = Set(layout.candidateIndices(in: scroll.documentVisibleRect).map { many[$0].id }).subtracting(initialCandidates)
        try require(!scrolledCandidates.isEmpty, "The scroll did not reveal new tiles")
        try await wait("Scrolled visible range did not settle") {
            requests.count >= initial.count + scrolledCandidates.count && active == 0
        }
        let fresh = requests.dropFirst(initial.count)
        try require(Set(fresh) == scrolledCandidates && fresh.count == scrolledCandidates.count, "Scrolled requests escaped visible range or repeated: \(fresh)")
        try require(peak == 2, "Expected two concurrent captures, observed \(peak)")
        let selectedTile = document.subviews[selectedIndex]
        selectedTile.layoutSubtreeIfNeeded()
        let controls = selectedTile.subviews.compactMap { $0 as? NSButton }
        let captions = selectedTile.subviews.compactMap { $0 as? NSTextField }
        guard controls.count == 2, captions.count == 1 else { throw Failure.check("Scrolled card controls unavailable") }
        let button = controls[0]
        let closeButton = controls[1]
        let selectedWindow = many[selectedIndex]
        let localCenter = CGPoint(x: selectedTile.bounds.midX, y: selectedTile.bounds.midY)
        let cardCenter = floating.convertPoint(toScreen: selectedTile.convert(localCenter, to: nil))
        try await wait("The scrolled card did not become the hover target") {
            preview.windowUnderPointer(at: cardCenter) == selectedWindow
        }
        let nextCard = document.subviews[selectedIndex + 1].frame
        let newOrigin = layout.horizontal ? CGPoint(x: nextCard.minX, y: 0) : CGPoint(x: 0, y: nextCard.minY)
        clip.scroll(to: newOrigin)
        try require(preview.windowUnderPointer(at: cardCenter) == many[selectedIndex + 1],
                    "Scrolling did not change the hover target under a stationary pointer")
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
        try require(button.accessibilityLabel() == selectedWindow.title, "Window title missing from accessibility")
        button.performClick(nil)
        try require(selected == selectedWindow.id, "Preview button selected the wrong window")
        try require(closeButton.accessibilityLabel()?.contains(longTitle) == true, "Close button lacks the window name")
        try require(selectedTile.bounds.contains(closeButton.frame) && closeButton.frame.maxY < PreviewPanelGeometry.labelHeight,
                    "Close button is outside the card's title row")
        try require(closeButton.frame.maxX < captions[0].frame.minX, "Close button must precede the title")
        try require(captions[0].font?.pointSize == 13, "Default title font size is not 13 pt")
        let closePoint = selectedTile.convert(CGPoint(x: closeButton.frame.midX, y: closeButton.frame.midY), to: document)
        try require(!closeButton.isHidden && selectedTile.hitTest(closePoint) === closeButton,
                    "The close button must be visible and clickable before hover")
        closeButton.performClick(nil)
        try require(closed == selectedWindow.id && floating.isVisible, "Close button did not target its own window")
        guard let middleClick = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown,
                                        mouseCursorPosition: .zero, mouseButton: .center).flatMap(NSEvent.init(cgEvent:)),
              let extraEvent = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown,
                                       mouseCursorPosition: .zero, mouseButton: .center) else {
            throw Failure.check("Could not construct auxiliary mouse events")
        }
        extraEvent.setIntegerValueField(.mouseEventButtonNumber, value: 3)
        guard let extraClick = NSEvent(cgEvent: extraEvent), extraClick.buttonNumber == 3 else {
            throw Failure.check("Could not construct an extra mouse button event")
        }
        closed = nil
        selected = nil
        button.otherMouseDown(with: extraClick)
        try require(closed == nil && selected == nil, "An extra mouse button triggered a card action")
        button.otherMouseDown(with: middleClick)
        try require(closed == selectedWindow.id && selected == nil, "Middle click did not close only its own window")
        preview.hide()
        print("PASS: scrolling, thumbnail concurrency, window selection, middle-click close, persistent close button and hit testing")

        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        preview.showMessage("First target", target: oldTarget)
        guard let firstFrame = preview.frame else { throw Failure.check("First target did not appear") }
        if reducedMotion {
            try require(floating.frame == firstFrame && floating.alphaValue == 1, "Reduced motion still animated the preview")
        } else {
            try require(floating.frame.minY < firstFrame.minY && floating.alphaValue < 1, "Preview did not begin below its resting position")
            let visibleEdge = CGPoint(x: floating.frame.midX, y: (floating.frame.minY + firstFrame.minY) / 2)
            try require(preview.contains(visibleEdge), "The visible edge should accept the pointer during entrance")
        }
        let nextTarget = DockTarget(pid: newTarget.pid, frame: anchor.offsetBy(dx: 60, dy: 0))
        preview.showMessage("Second target", target: nextTarget)
        guard let secondFrame = preview.frame else { throw Failure.check("Second target did not appear") }
        try require(secondFrame.minX > firstFrame.minX, "Second target is not to the right of the first")
        try require(floating.isVisible && floating.alphaValue == 1, "Switching targets replayed the fade")
        if reducedMotion {
            try require(floating.frame == secondFrame, "Reduced motion still slid between targets")
        } else {
            try require(floating.frame.minX == firstFrame.minX && floating.frame.minY == secondFrame.minY,
                        "Rightward slide did not start at the first target's horizontal position")
            try await wait("Preview did not slide toward the right") {
                floating.frame.minX > firstFrame.minX
            }
            let turningPoint = floating.frame.minX
            preview.showMessage("First target again", target: oldTarget)
            try require(floating.alphaValue == 1 && floating.frame.minX == turningPoint,
                        "Reversing the slide jumped or restarted the fade")
            try await wait("Preview did not slide back to the left") {
                floating.frame == firstFrame && floating.alphaValue == 1
            }
        }
        preview.hide()
        preview.showMessage("Second target after dismissal", target: nextTarget)
        if !reducedMotion {
            try require(floating.alphaValue < 1, "Opening after dismissal lost the entrance fade")
        }
        try await wait("Second target did not settle at its resting position") {
            floating.frame == secondFrame && floating.alphaValue == 1
        }
        preview.showMessage("Updated second target", target: nextTarget)
        try require(floating.frame == preview.frame && floating.alphaValue == 1, "Updating a visible panel replayed its entrance")
        preview.hide()
        print("PASS: first entrance, opaque Dock slide, rapid reversal, reopen and visible updates")

        let namedApp = DockTarget(pid: oldTarget.pid, frame: anchor, applicationName: "Fixture App")
        preview.show(windows: windows(pid: namedApp.pid, count: 3, names: ["", "  ", "Document"]),
                     target: namedApp, onSelect: { _ in }, onThumbnail: { _, _ in nil })
        let labels = document.subviews.compactMap {
            $0.subviews.compactMap { $0 as? NSButton }.first?.accessibilityLabel()
        }
        try require(labels == ["Fixture App", "Fixture App", "Document"],
                    "Blank titles should use the application name and preserve named windows")

        guard let hoverCard = document.subviews.first,
              let hoverLayer = hoverCard.layer?.sublayers?.first(where: { $0.cornerCurve == .continuous }),
              let entered = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: floating.windowNumber, context: nil, eventNumber: 0,
                                                  trackingNumber: 0, userData: nil),
              let exited = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: floating.windowNumber, context: nil, eventNumber: 0,
                                                 trackingNumber: 0, userData: nil)
        else { throw Failure.check("Could not construct the card's pointer events") }
        hoverCard.mouseEntered(with: entered)
        try require(hoverLayer.opacity == 1, "Hover should reveal the card highlight")
        try require((hoverLayer.animation(forKey: "opacity") == nil) == reducedMotion,
                    "Hover should animate only when Reduce Motion is off")
        let appearances: [(NSAppearance.Name, Bool)] = [(.aqua, false), (.darkAqua, true)]
        for (appearance, dark) in appearances {
            hoverCard.appearance = NSAppearance(named: appearance)
            guard let background = hoverLayer.backgroundColor, let border = hoverLayer.borderColor,
                  let tint = NSColor(cgColor: background)?.usingColorSpace(.sRGB) else {
                throw Failure.check("Hovered card lost its fill or outline in \(appearance)")
            }
            try require(abs(tint.redComponent - tint.blueComponent) < 0.02 && (tint.redComponent > 0.5) == dark,
                        "Hover fill is not neutral or did not adapt in \(appearance)")
            try require(hoverLayer.borderWidth > 0 && border.alpha > background.alpha,
                        "Hover outline should be clearer than the fill in \(appearance)")
            if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                try require(border.alpha >= 0.5, "High contrast hover outline is too faint")
            }
        }
        hoverCard.mouseExited(with: exited)
        try require(hoverLayer.opacity == 0,
                    "Hover appearance lingered after the pointer left")
        hoverCard.mouseEntered(with: entered)
        try require(hoverLayer.opacity == 1, "A rapid return did not restore hover feedback")
        hoverCard.mouseExited(with: exited)
        preview.hide()
        print("PASS: application name fills blank card titles and accessibility labels")
        print("PASS: neutral hover styling, motion preference and rapid pointer reversal")
        try await verifyPeek(app, screen: screen)

        guard CommandLine.arguments.count > 1 else { return }
        let names = ["Trip confirmations", "Order notes", "Team inbox"]
        let colors = [picture(0.16, 0.36, 0.68, detailed: true), picture(0.25, 0.45, 0.36, detailed: true), picture(0.44, 0.26, 0.57, detailed: true)]
        preview.show(windows: windows(pid: oldTarget.pid, count: 3, names: names), target: oldTarget, onSelect: { _ in }) { window, _ in
            colors[Int(window.id) - 1]
        }
        try await Task.sleep(for: .milliseconds(200))
        guard let image = viewBitmap(content)?.representation(using: .png, properties: [:]) else {
            throw Failure.check("Could not render the synthetic panel to PNG")
        }
        let path = CommandLine.arguments[1]
        try image.write(to: URL(fileURLWithPath: path))
        print("Synthetic panel screenshot: \(path)")
        preview.hide()
    }

    @MainActor static func verifyPeek(_ app: NSApplication, screen: NSScreen) async throws {
        let windowA = PreviewWindow(id: 81, pid: 500, title: "A", frame: CGRect(x: 80, y: 120, width: 360, height: 220))
        let windowB = PreviewWindow(id: 82, pid: 501, title: "B", frame: windowA.frame.offsetBy(dx: 400, dy: 0))
        let oldImage = picture(0.05, 0.75, 0.1)
        let latestImage = picture(0.8, 0.02, 0.07)
        var pending: [Int: CheckedContinuation<CGImage, Never>] = [:]
        var started: [PreviewWindow] = []
        var available = true
        let peek = WindowPeek(capture: { window, _ in
            let request = started.count
            started.append(window)
            return await withCheckedContinuation { pending[request] = $0 }
        }, onScreenFrame: { available ? $0.frame : nil }, hasPermission: { true })
        defer {
            peek.clear()
            for continuation in pending.values { continuation.resume(returning: oldImage) }
        }

        var hovered: PreviewWindow?
        func hover(_ window: PreviewWindow?) {
            hovered = window
            peek.update(window) { hovered == $0 }
        }
        func overlay() -> NSWindow? { app.windows.first { $0.title == "Dock Window Peek" && $0.isVisible } }
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        hover(windowA)
        try await Task.sleep(for: .milliseconds(70))
        try require(started.isEmpty, "Peek captured before the dwell time")
        hover(nil)
        try await Task.sleep(for: .milliseconds(195))
        try require(started.isEmpty && overlay() == nil, "A quick pass started a capture")
        hover(windowA)
        try await wait("First A capture did not start") { pending[0] != nil }
        hover(windowB)
        try await wait("B capture did not start") { pending[1] != nil }
        hover(windowA)
        try await wait("Second A capture did not start") { pending[2] != nil }
        try require(started == [windowA, windowB, windowA], "Hover A→B→A captured the wrong windows")
        pending.removeValue(forKey: 0)?.resume(returning: oldImage)
        pending.removeValue(forKey: 1)?.resume(returning: oldImage)
        try await Task.sleep(for: .milliseconds(50))
        try require(overlay() == nil, "A late result crossed hover sessions")
        pending.removeValue(forKey: 2)?.resume(returning: latestImage)
        try await wait("The latest peek did not appear") { overlay() != nil }
        guard let panel = overlay() else { throw Failure.check("Peek panel unavailable") }
        try require(panel.frame == DockAccess.appKitFrame(windowA.frame, primaryTop: screen.frame.maxY),
                    "Peek did not use the target window's desktop frame")
        try require(panel.ignoresMouseEvents && !panel.canBecomeKey && !panel.canBecomeMain && !panel.isKeyWindow,
                    "Peek can intercept user input")
        try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground, "Peek changed the foreground app")
        try require(panel.contentView.flatMap(viewBitmap).flatMap {
            $0.colorAt(x: $0.pixelsWide / 2, y: $0.pixelsHigh / 2)?.usingColorSpace(.sRGB)
        }.map { $0.redComponent > 0.65 && $0.greenComponent < 0.15 } == true, "Peek did not draw the latest image")
        hover(nil)
        try require(overlay() == nil && (panel.contentView?.subviews.first as? NSImageView)?.image == nil,
                    "Leaving did not immediately hide and release the peek image")

        hover(windowB)
        try await wait("Capture before a close did not start") { pending[3] != nil }
        available = false
        pending.removeValue(forKey: 3)?.resume(returning: oldImage)
        try await Task.sleep(for: .milliseconds(50))
        try require(overlay() == nil, "A window that left the desktop appeared in a peek")
        hover(nil)
        hover(windowB)
        try await Task.sleep(for: .milliseconds(220))
        try require(started.count == 4 && overlay() == nil, "An offscreen window requested a peek capture")
        print("PASS: peek dwell, A→B→A cancellation, frame, focus, immediate hide and offscreen fallback")
    }
}
