import CoreGraphics
import Testing
@testable import DockPreview

struct DockAccessTests {
    private let frame = CGRect(x: 100, y: 150, width: 600, height: 400)

    @Test func testQuartzAndAppKitUseTheSamePrimaryDisplayOriginAcrossScreens() {
        let primaryTop: CGFloat = 900
        let leftDock = CGRect(x: -1024, y: 400, width: 80, height: 80)
        let aboveDock = CGRect(x: 500, y: -110, width: 72, height: 72)

        for dock in [leftDock, aboveDock] {
            let appKit = DockAccess.appKitFrame(dock, primaryTop: primaryTop)
            let quartzCenter = DockAccess.quartzPoint(CGPoint(x: appKit.midX, y: appKit.midY), primaryTop: primaryTop)
            #expect(quartzCenter == CGPoint(x: dock.midX, y: dock.midY))
        }
        #expect(DockAccess.appKitFrame(aboveDock, primaryTop: primaryTop).minY == 938)
    }

    @Test func testDockEdgeCheckAllowsBottomLeftAndRightOfSecondaryScreen() {
        let screen = CGRect(x: -1920, y: 900, width: 1920, height: 1080)
        #expect(DockAccess.isNearDockEdge(CGPoint(x: -1910, y: 1400), screen: screen))
        #expect(DockAccess.isNearDockEdge(CGPoint(x: -10, y: 1400), screen: screen))
        #expect(DockAccess.isNearDockEdge(CGPoint(x: -960, y: 915), screen: screen))
        #expect(!DockAccess.isNearDockEdge(CGPoint(x: -960, y: 1600), screen: screen))
        #expect(!DockAccess.isNearDockEdge(CGPoint(x: -960, y: 890), screen: screen))
    }

    @Test func testSameTitleWindowsRequireMatchingFrame() {
        let target = identity("Untitled", frame: frame)
        let nearby = identity("Untitled", frame: frame.offsetBy(dx: 1, dy: -1))
        let moved = identity("Untitled", frame: frame.offsetBy(dx: 30, dy: 9))
        #expect(DockAccess.matchingWindow(target, among: [moved, nearby]) == 1)
        #expect(DockAccess.matchingWindow(target, among: [target, nearby]) == nil)
    }

    @Test func testOverlappingWindowsRequireUnambiguousTitle() {
        let target = identity("Report", frame: frame)
        let other = identity("Different report", frame: frame)
        let blank = identity("", frame: frame)
        #expect(DockAccess.matchingWindow(target, among: [other, target]) == 1)
        #expect(DockAccess.matchingWindow(target, among: [other]) == nil)
        #expect(DockAccess.matchingWindow(target, among: [blank, target]) == nil)
        #expect(DockAccess.matchingWindow(blank, among: [target]) == 0)
    }

    @Test func testMinimizedWindowCanMatchUniqueLiveTitleWithMissingOrDifferentFrame() {
        let target = identity("Report", frame: frame)
        let minimized = identity("Report", frame: nil, minimized: true)
        let moved = identity("Report", frame: frame.offsetBy(dx: 150, dy: 0), minimized: true)
        let visible = identity("Report", frame: moved.frame)
        #expect(DockAccess.matchingWindow(target, among: [minimized], liveOffscreenTitleMatches: 1) == 0)
        #expect(DockAccess.matchingWindow(target, among: [moved], liveOffscreenTitleMatches: 1) == 0)
        #expect(DockAccess.matchingWindow(target, among: [visible], liveOffscreenTitleMatches: 1) == nil)
        #expect(DockAccess.matchingWindow(target, among: [minimized]) == nil)
    }

    @Test func testDifferentTitlesRequireUniqueIdenticalBoundsInBothLists() {
        let target = identity("New tab", frame: frame)
        let edge = identity("New tab - Microsoft Edge", frame: frame)
        let sameBounds = identity("Another document", frame: frame)
        let nearby = identity(edge.title, frame: frame.offsetBy(dx: 1, dy: 0))
        let unknownBounds = identity("Unknown", frame: nil)
        #expect(DockAccess.matchingWindow(target, among: [edge], liveFrameIsUnique: true) == 0)
        #expect(DockAccess.matchingWindow(target, among: [edge], liveFrameIsUnique: false) == nil)
        #expect(DockAccess.matchingWindow(target, among: [edge, sameBounds], liveFrameIsUnique: true) == nil)
        #expect(DockAccess.matchingWindow(target, among: [nearby], liveFrameIsUnique: true) == nil)
        #expect(DockAccess.matchingWindow(target, among: [edge, unknownBounds], liveFrameIsUnique: true) == nil)
    }

    @Test func testMinimizedTitleFallbackRejectsDuplicateTitlesInEitherWindowList() {
        let target = identity("Report", frame: frame)
        let moved = identity("Report", frame: frame.offsetBy(dx: 150, dy: 0), minimized: true)
        let duplicate = identity("Report", frame: frame.offsetBy(dx: -150, dy: 0))
        let unknown = identity(nil, frame: nil, minimized: true)
        #expect(DockAccess.matchingWindow(target, among: [moved], liveOffscreenTitleMatches: 2) == nil)
        #expect(DockAccess.matchingWindow(target, among: [moved, duplicate], liveOffscreenTitleMatches: 1) == nil)
        #expect(DockAccess.matchingWindow(target, among: [moved, unknown], liveOffscreenTitleMatches: 1) == nil)
    }

    @Test func testClickMustReleaseCloseToMouseDownAndBeforeLongPress() {
        let start = CGPoint(x: 20, y: 10)
        #expect(DockAccess.isShortClick(from: start, to: CGPoint(x: 22, y: 12), elapsed: 0.2))
        #expect(!DockAccess.isShortClick(from: start, to: CGPoint(x: 25, y: 10), elapsed: 0.2))
        #expect(!DockAccess.isShortClick(from: start, to: start, elapsed: 0.6))
        #expect(!DockAccess.isShortClick(from: start, to: start, elapsed: -0.1))
    }

    private func identity(_ title: String?, frame: CGRect?, minimized: Bool = false) -> DockWindowIdentity {
        DockWindowIdentity(title: title, frame: frame, isMinimized: minimized)
    }
}
