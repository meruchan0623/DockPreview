import AppKit
import ApplicationServices

func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success ? result : nil
}
func point(_ element: AXUIElement) -> CGPoint? {
    guard let raw = value(element, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    var result = CGPoint.zero
    return AXValueGetValue(raw as! AXValue, .cgPoint, &result) ? result : nil
}
func size(_ element: AXUIElement) -> CGSize? {
    guard let raw = value(element, kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    var result = CGSize.zero
    return AXValueGetValue(raw as! AXValue, .cgSize, &result) ? result : nil
}
func find(_ element: AXUIElement, depth: Int = 0, matching: (AXUIElement) -> Bool) -> AXUIElement? {
    if matching(element) { return element }
    guard depth < 9 else { return nil }
    for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        if let match = find(child, depth: depth + 1, matching: matching) { return match }
    }
    return nil
}
func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
func require(_ test: @autoclosure () -> Bool, _ message: String) {
    guard test() else { print("FAIL: \(message)"); exit(1) }
    print("PASS: \(message)")
}
func move(_ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
}
func postClick(_ point: CGPoint, hold: Double) {
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
        if type == .leftMouseDown { pause(hold) }
    }
}
func click(_ point: CGPoint) {
    move(point); pause(0.1)
    postClick(point, hold: 0.08)
    pause(1.08)
}
var savedCursor: CGPoint?
atexit { if let savedCursor { CGWarpMouseCursorPosition(savedCursor) } }
let args = CommandLine.arguments
require(args.count == 3 && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess(), "arguments and probe permissions")
guard let pid = Int32(args[1]), let fixture = NSRunningApplication.runningApplications(withBundleIdentifier: "local.codex.DockPreviewAXFixture").first,
      let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { print("FAIL: processes"); exit(1) }
let app = AXUIElementCreateApplication(pid)
let fx = AXUIElementCreateApplication(fixture.processIdentifier)
let dockAX = AXUIElementCreateApplication(dock.processIdentifier)
savedCursor = CGEvent(source: nil)!.location
func dockIcon() -> AXUIElement? {
    find(dockAX, matching: { (value($0, kAXTitleAttribute) as? String) == "DockPreview AX Fixture" })
}
func iconCenter() -> CGPoint? {
    guard let item = dockIcon(),
          let p = point(item), let s = size(item), s.width > 0, s.height > 0 else { return nil }
    return CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
}
func panel() -> AXUIElement? {
    (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).first { (value($0, kAXTitleAttribute) as? String) == "Dock Preview" }
}
func panelButtons(_ panel: AXUIElement) -> [AXUIElement] {
    let area = find(panel, matching: { (value($0, kAXRoleAttribute) as? String) == kAXScrollAreaRole })
    return area.flatMap { value($0, kAXChildrenAttribute) as? [AXUIElement] }?.filter { (value($0, kAXRoleAttribute) as? String) == kAXButtonRole } ?? []
}
func cards(_ panel: AXUIElement) -> [AXUIElement] {
    panelButtons(panel).filter { (value($0, kAXIdentifierAttribute) as? String) != "close-window" }
}
func waitFor(_ condition: () -> Bool) -> Bool {
    for _ in 0..<50 {
        if condition() { return true }
        pause(0.04)
    }
    return false
}
func postKey(_ key: CGKeyCode, down: Bool, flags: CGEventFlags = []) {
    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return }
    event.flags = flags
    event.post(tap: .cghidEventTap)
}
func verifyDockMenu(_ label: String, open: (AXUIElement, CGPoint) -> Void) {
    guard let (_, center) = hover(), let icon = dockIcon() else {
        require(false, "fixture preview available before \(label)")
        return
    }
    func menuIsOpen() -> Bool { value(icon, "AXShownMenuUIElement") != nil }
    open(icon, center)
    require(waitFor { menuIsOpen() }, "\(label) opens the native Dock menu")
    require(waitFor { panel() == nil }, "\(label) dismisses the preview")
    var previewStayedHidden = true
    for offset in [2.0, -2.0, 0.0] {
        move(CGPoint(x: center.x + offset, y: center.y))
        for _ in 0..<5 {
            pause(0.1)
            if panel() != nil { previewStayedHidden = false }
        }
    }
    require(menuIsOpen() && previewStayedHidden, "hover stays suppressed while the \(label) menu is open")
    postKey(53, down: true)
    postKey(53, down: false)
    require(waitFor { !menuIsOpen() }, "Escape closes the \(label) menu")
    require(hover() != nil, "hover resumes after the \(label) menu closes")
}
func openMenuByClick(at point: CGPoint, button: CGMouseButton, flags: CGEventFlags = []) {
    let types: [CGEventType] = button == .right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
    for type in types {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        else { continue }
        event.flags = flags
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
        pause(0.08)
    }
}
struct ScreenWindow {
    let id: CGWindowID
    let pid: pid_t
    let layer: Int
    let frame: CGRect

    init?(_ entry: [String: Any]) {
        guard let id = entry[kCGWindowNumber as String] as? NSNumber,
              let owner = entry[kCGWindowOwnerPID as String] as? NSNumber,
              let layer = entry[kCGWindowLayer as String] as? NSNumber,
              let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        self.id = id.uint32Value
        pid = owner.int32Value
        self.layer = layer.intValue
        self.frame = frame
    }
}
func screenWindows() -> [ScreenWindow] {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []).compactMap(ScreenWindow.init)
}
func centerOf(_ element: AXUIElement) -> CGPoint? {
    guard let origin = point(element), let size = size(element) else { return nil }
    return CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
}
func focusedApplicationPID() -> pid_t? {
    guard let application = value(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute) else { return nil }
    var pid: pid_t = 0
    return AXUIElementGetPid(application as! AXUIElement, &pid) == .success ? pid : nil
}
func verifyFastSelection(_ preview: AXUIElement) {
    let secondTitle = "DockPreview AX Fixture — Window 2"
    guard let second = cards(preview).first(where: { (value($0, kAXDescriptionAttribute) as? String) == secondTitle }),
          let cardPoint = centerOf(second),
          let secondWindow = (value(fx, kAXWindowsAttribute) as? [AXUIElement])?.first(where: {
              (value($0, kAXTitleAttribute) as? String) == secondTitle
          }), let windowOrigin = point(secondWindow), let windowSize = size(secondWindow) else {
        require(false, "second card and its window are available for the fast click")
        exit(1)
    }
    let windowFrame = CGRect(origin: windowOrigin, size: windowSize)
    move(cardPoint)
    postClick(cardPoint, hold: 0.065)
    func focusedTitle() -> String? {
        value(fx, kAXFocusedWindowAttribute).flatMap { value($0 as! AXUIElement, kAXTitleAttribute) } as? String
    }
    func frontAtTarget() -> ScreenWindow? {
        let normal = Int(CGWindowLevelForKey(.normalWindow))
        return screenWindows().first { $0.layer == normal && $0.frame.intersects(windowFrame) }
    }
    let selected = waitFor {
        guard focusedApplicationPID() == fixture.processIdentifier, focusedTitle() == secondTitle else { return false }
        let front = frontAtTarget()
        return front?.pid == fixture.processIdentifier && front?.frame == windowFrame && panel() == nil
    }
    if !selected {
        print("Fast click at \(cardPoint), expected window at \(windowFrame)")
        print("Focused app PID \(String(describing: focusedApplicationPID())), focused window \(focusedTitle() ?? "none")")
        print("Top overlapping window \(String(describing: frontAtTarget())), preview visible \(panel() != nil)")
    }
    require(selected, "fast mouse click brings the exact second window to the front")
}
func verifyPeek(_ panel: AXUIElement, dockPoint: CGPoint) {
    guard let cover = NSRunningApplication.runningApplications(withBundleIdentifier: "local.codex.DockPreviewCoverFixture").first,
          let second = (value(fx, kAXWindowsAttribute) as? [AXUIElement])?.first(where: {
              (value($0, kAXTitleAttribute) as? String)?.hasSuffix("Window 2") == true
          }),
          let targetOrigin = point(second), let targetSize = size(second),
          let card = cards(panel).first(where: {
              (value($0, kAXDescriptionAttribute) as? String)?.hasSuffix("Window 2") == true
          }), let cardPoint = centerOf(card) else {
        require(false, "peek fixture and second card available")
        return
    }
    let coverAX = AXUIElementCreateApplication(cover.processIdentifier)
    require(NSWorkspace.shared.frontmostApplication?.processIdentifier == cover.processIdentifier, "cover owns the foreground")
    guard let field = find(coverAX, matching: { (value($0, kAXRoleAttribute) as? String) == kAXTextFieldRole }),
          let initialText = value(field, kAXValueAttribute) as? String else {
        require(false, "cover has an editable keyboard focus field")
        return
    }
    let targetFrame = CGRect(origin: targetOrigin, size: targetSize)
    if ProcessInfo.processInfo.environment["DOCKPREVIEW_TEST_SECONDARY"] == "1" {
        require(!CGDisplayBounds(CGMainDisplayID()).intersects(targetFrame), "peek target is on a secondary display")
    }
    let normal = Int(CGWindowLevelForKey(.normalWindow))
    func ordinaryOrder() -> [CGWindowID] {
        screenWindows().filter {
            $0.layer == normal && ($0.pid == cover.processIdentifier || $0.pid == fixture.processIdentifier)
        }.map(\.id)
    }
    let before = screenWindows()
    guard let targetIndex = before.firstIndex(where: { $0.pid == fixture.processIdentifier && $0.frame == targetFrame }),
          let coverIndex = before.firstIndex(where: { $0.pid == cover.processIdentifier && $0.layer == normal }) else {
        require(false, "both test windows are on the current desktop")
        return
    }
    require(coverIndex < targetIndex && before[coverIndex].frame.contains(targetFrame), "target window is fully occluded")
    let originalOrder = ordinaryOrder()
    let floating = Int(CGWindowLevelForKey(.floatingWindow))
    func peekIndex(in windows: [ScreenWindow]) -> Int? {
        windows.firstIndex { $0.pid == pid && $0.layer == floating && $0.frame == targetFrame }
    }
    move(cardPoint)
    require(waitFor { peekIndex(in: screenWindows()) != nil }, "thumbnail hover presents a peek at the target's frame")
    let withPeek = screenWindows()
    guard let overlayIndex = peekIndex(in: withPeek),
          let currentCoverIndex = withPeek.firstIndex(where: { $0.id == before[coverIndex].id }),
          let thumbnailIndex = withPeek.firstIndex(where: { $0.pid == pid && $0.frame.contains(cardPoint) }) else {
        require(false, "cover, peek and thumbnails are all ordered onscreen")
        return
    }
    require(thumbnailIndex < overlayIndex && overlayIndex < currentCoverIndex, "peek is above the cover and below the thumbnails")
    require(NSWorkspace.shared.frontmostApplication?.processIdentifier == cover.processIdentifier, "peek preserves the foreground app")
    let characters: [UniChar] = [120]
    for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: down) else { continue }
        characters.withUnsafeBufferPointer { event.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress) }
        event.post(tap: .cghidEventTap)
    }
    require(waitFor { (value(field, kAXValueAttribute) as? String).map { $0 != initialText } == true },
            "keyboard input still reaches the cover's text field")
    move(dockPoint)
    require(waitFor { peekIndex(in: screenWindows()) == nil }, "leaving the card removes the peek")
    require(ordinaryOrder() == originalOrder && NSWorkspace.shared.frontmostApplication?.processIdentifier == cover.processIdentifier,
            "leaving preserves the original window order and foreground app")
}
func iconHit(_ position: CGPoint) -> Bool {
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(position.x), Float(position.y), &hit) == .success else { return false }
    for _ in 0..<6 {
        guard let current = hit else { break }
        if (value(current, kAXTitleAttribute) as? String) == "DockPreview AX Fixture" { return true }
        hit = value(current, kAXParentAttribute).map { $0 as! AXUIElement }
    }
    return false
}
var confirmedIconHit = false
func hover() -> (AXUIElement, CGPoint)? {
    for _ in 0..<12 {
        guard let center = iconCenter() else { pause(0.5); continue }
        for offset in [-2.0, 2.0, 0.0] { move(CGPoint(x: center.x + offset, y: center.y)); pause(0.2) }
        pause(0.6)
        guard let current = iconCenter(), iconHit(current) else { continue }
        confirmedIconHit = true
        if let panel = panel(), cards(panel).contains(where: {
            (value($0, kAXDescriptionAttribute) as? String)?.hasPrefix("DockPreview AX Fixture — ") == true
        }) { return (panel, center) }
    }
    return nil
}
if args[2] == "permissions" {
    for _ in 0..<30 {
        let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        if windows.contains(where: { find($0, matching: { (value($0, kAXRoleAttribute) as? String) == kAXSheetRole }) != nil }) {
            print("BLOCKED: startup accessibility permission sheet; no authorization changed")
            exit(2)
        }
        pause(0.1)
    }
    print("No startup permission sheet observed")
} else if args[2] == "settings" {
    let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
    require(windows.contains { (value($0, kAXTitleAttribute) as? String)?.contains("DockPreview") == true }, "manual reopen shows settings")
} else if args[2] == "single" {
    guard let window = (value(fx, kAXWindowsAttribute) as? [AXUIElement])?.first, let center = iconCenter() else { exit(1) }
    for _ in 0..<20 {
        _ = fixture.activate(); pause(0.2)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == fixture.processIdentifier { break }
    }
    require(NSWorkspace.shared.frontmostApplication?.processIdentifier == fixture.processIdentifier, "fixture frontmost")
    require((value(window, kAXMinimizedAttribute) as? Bool) == false, "single starts restored")
    click(center); require((value(window, kAXMinimizedAttribute) as? Bool) == true, "Dock click minimizes")
    guard let restoreCenter = iconCenter() else { exit(1) }
    click(restoreCenter); require((value(window, kAXMinimizedAttribute) as? Bool) == false, "Dock click restores")
    require(value(fx, kAXFocusedWindowAttribute).map { CFEqual($0, window) } == true, "restored window focused")
} else if args[2] == "fullscreen" {
    guard let window = (value(fx, kAXWindowsAttribute) as? [AXUIElement])?.first,
          let dockPoint = iconCenter() else { exit(1) }
    let fullScreen = "AXFullScreen"
    require(AXUIElementSetAttributeValue(window, fullScreen as CFString, kCFBooleanTrue) == .success, "fixture requested full screen")
    require(waitFor { value(window, fullScreen) as? Bool == true }, "fixture entered full screen")

    let display = CGDisplayBounds(CGMainDisplayID())
    let dockEdges = [CGPoint(x: display.minX + 1, y: dockPoint.y), CGPoint(x: display.maxX - 1, y: dockPoint.y),
                     CGPoint(x: dockPoint.x, y: display.maxY - 1)]
    let edgePoint = dockEdges.min { hypot($0.x - dockPoint.x, $0.y - dockPoint.y) < hypot($1.x - dockPoint.x, $1.y - dockPoint.y) }
    if let edgePoint {
        move(edgePoint)
        for _ in 0..<4 {
            pause(0.15)
            guard let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: edgePoint, mouseButton: .left) else { continue }
            event.setIntegerValueField(.mouseEventDeltaX, value: Int64(edgePoint.x - dockPoint.x))
            event.setIntegerValueField(.mouseEventDeltaY, value: Int64(edgePoint.y - dockPoint.y))
            event.post(tap: .cghidEventTap)
        }
    }
    guard let (thumbnails, _) = hover(), let card = cards(thumbnails).first, let cardPoint = centerOf(card),
          let origin = point(window), let size = size(window) else {
        print("Full-screen diagnostics: Dock AX hit=\(confirmedIconHit), icon=\(String(describing: iconCenter())), "
              + "panel=\(panel() != nil), fixture screen windows=\(screenWindows().filter { $0.pid == fixture.processIdentifier }.map { ($0.layer, $0.frame) })")
        require(false, "the Dock exposes a card for the active full-screen fixture")
        exit(1)
    }
    let frame = CGRect(origin: origin, size: size)
    func peekIsVisible() -> Bool {
        screenWindows().contains {
            $0.pid == pid && $0.layer == Int(CGWindowLevelForKey(.floatingWindow)) && $0.frame == frame
        }
    }
    move(cardPoint)
    require(waitFor { peekIsVisible() }, "peek is visible above the active full-screen window")
    require(AXUIElementSetAttributeValue(window, fullScreen as CFString, kCFBooleanFalse) == .success, "fixture left its full-screen Space")
    require(waitFor { !peekIsVisible() }, "leaving the active full-screen Space removes the peek")
} else {
    if let window = (value(app, kAXWindowsAttribute) as? [AXUIElement])?.first {
        let sheet = find(window, matching: { (value($0, kAXRoleAttribute) as? String) == kAXSheetRole })
        if sheet != nil { print("BLOCKED: startup permission sheet present; no authorization changed"); exit(2) }
        if let close = value(window, kAXCloseButtonAttribute) { _ = AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString) }
    }
    if let cover = NSRunningApplication.runningApplications(withBundleIdentifier: "local.codex.DockPreviewCoverFixture").first,
       NSWorkspace.shared.frontmostApplication?.processIdentifier != cover.processIdentifier {
        _ = AXUIElementSetAttributeValue(AXUIElementCreateApplication(cover.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        _ = waitFor { NSWorkspace.shared.frontmostApplication?.processIdentifier == cover.processIdentifier }
    }
    guard let (firstPanel, _) = hover() else { print("FAIL: preview panel absent; fixture Dock AX hit confirmed=\(confirmedIconHit)"); exit(1) }
    let titles = cards(firstPanel).compactMap { value($0, kAXDescriptionAttribute) as? String }
    require(titles.count == 2 && Set(titles) == Set(["DockPreview AX Fixture — Window 1", "DockPreview AX Fixture — Window 2"]), "exactly two fixture cards")
    if args[2] == "fast-click" {
        verifyFastSelection(firstPanel)
        exit(0)
    }
    verifyDockMenu("right-click") { _, point in openMenuByClick(at: point, button: .right) }
    verifyDockMenu("Control-click") { _, point in
        postKey(59, down: true, flags: .maskControl)
        openMenuByClick(at: point, button: .left, flags: .maskControl)
        postKey(59, down: false)
    }
    verifyDockMenu("accessibility action") { icon, _ in
        require(AXUIElementPerformAction(icon, kAXShowMenuAction as CFString) == .success, "AXShowMenu action succeeded")
    }
    guard let (peekPanel, center) = hover() else { print("FAIL: preview panel absent before peek check"); exit(1) }
    verifyPeek(peekPanel, dockPoint: center)
    var display = CGMainDisplayID()
    var displaysFound: UInt32 = 0
    _ = CGGetDisplaysWithPoint(center, 1, &display, &displaysFound)
    let bounds = CGDisplayBounds(display)
    move(CGPoint(x: bounds.midX, y: bounds.midY))
    pause(1)
    require(panel() == nil, "visible panel dismissed after leaving")
    guard let (secondPanel, _) = hover() else { print("FAIL: preview panel absent on second hover"); exit(1) }
    guard fixture.bundleIdentifier == "local.codex.DockPreviewAXFixture" else { exit(1) }
    kill(fixture.processIdentifier, SIGUSR1)
    var renamed = false
    for _ in 0..<30 {
        if let current = panel(), cards(current).contains(where: { (value($0, kAXDescriptionAttribute) as? String) == "DockPreview AX Fixture — Window 2 renamed" }) { renamed = true; break }
        pause(0.2)
    }
    require(renamed, "stationary pointer observes fixture title change")
    let current = panel() ?? secondPanel
    guard let second = cards(current).first(where: { (value($0, kAXDescriptionAttribute) as? String) == "DockPreview AX Fixture — Window 2 renamed" }) else { exit(1) }
    require(AXUIElementPerformAction(second, kAXPressAction as CFString) == .success, "press second card")
    pause(1)
    let focused = value(fx, kAXFocusedWindowAttribute).flatMap { value($0 as! AXUIElement, kAXTitleAttribute) } as? String
    require(focused == "DockPreview AX Fixture — Window 2 renamed", "second window focused")
    guard let (closePanel, _) = hover(),
          let closeSecond = panelButtons(closePanel).first(where: {
              (value($0, kAXIdentifierAttribute) as? String) == "close-window"
                  && (value($0, kAXDescriptionAttribute) as? String)?.hasSuffix("Window 2 renamed") == true
          }), let closeOrigin = point(closeSecond), let closeSize = size(closeSecond) else {
        print("FAIL: second card's close control absent")
        exit(1)
    }
    click(CGPoint(x: closeOrigin.x + closeSize.width / 2, y: closeOrigin.y + closeSize.height / 2))
    let expected = ["DockPreview AX Fixture — Window 1"]
    func remainingWindows() -> [String] {
        (value(fx, kAXWindowsAttribute) as? [AXUIElement] ?? [])
            .compactMap { value($0, kAXTitleAttribute) as? String }
    }
    func remainingCards() -> [String] {
        panel().map { cards($0).compactMap { value($0, kAXDescriptionAttribute) as? String } } ?? []
    }
    for _ in 0..<30 {
        if remainingWindows() == expected, remainingCards() == expected { break }
        pause(0.2)
    }
    print("Remaining windows: \(remainingWindows()); remaining cards: \(remainingCards())")
    require(remainingWindows() == expected, "only the clicked card's window closed")
    require(remainingCards() == expected, "preview refreshed to the remaining window")
}
