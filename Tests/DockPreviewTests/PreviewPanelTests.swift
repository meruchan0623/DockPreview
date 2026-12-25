import CoreGraphics
import Testing
@testable import DockPreview

struct PreviewPanelTests {
    @Test func peekClipsAcrossDisplaysWithoutMovingOrResizingWindowContent() throws {
        let displays: [WindowPeekPlacement.Display] = [
            .init(frame: CGRect(x: 0, y: 0, width: 1200, height: 800), scale: 1),
            .init(frame: CGRect(x: -900, y: 250, width: 900, height: 700), scale: 2)
        ]
        let frame = CGRect(x: -450, y: -95, width: 510, height: 220)
        let placement = try #require(WindowPeekPlacement(quartzFrame: frame, displays: displays))
        #expect(placement.frame == CGRect(x: -450, y: 675, width: 450, height: 220))
        #expect(placement.imageFrame == CGRect(x: 0, y: 0, width: 510, height: 220))
        #expect(placement.pixelSize == CGSize(width: 1020, height: 440))

        let clipped = try #require(WindowPeekPlacement(quartzFrame: frame.offsetBy(dx: 0, dy: -100), displays: displays))
        #expect(clipped.frame == CGRect(x: -450, y: 775, width: 450, height: 175))
        #expect(clipped.imageFrame == placement.imageFrame)
        #expect(WindowPeekPlacement(quartzFrame: frame.offsetBy(dx: -2000, dy: 0), displays: displays) == nil)
    }

    @Test func testBottomDockPlacementClampsPanelBesideSecondaryDisplayBoundary() throws {
        let screen = CGRect(x: -1280, y: 166, width: 1280, height: 800)
        let visible = CGRect(x: -1280, y: 228, width: 1280, height: 712)
        let icon = CGRect(x: -1272, y: 170, width: 56, height: 56)
        let primary = CGRect(x: 0, y: 0, width: 1728, height: 1117)

        #expect(PreviewPanelGeometry.screenIndex(for: icon, screens: [primary, screen]) == 1)
        let placement = PreviewPanelGeometry.Placement(anchor: icon, screen: screen, visibleFrame: visible)
        let layout = try #require(PreviewPanelGeometry.layout(count: 3, placement: placement, scale: 1))

        #expect(layout.horizontal)
        #expect(layout.frame.minX == visible.minX)
        #expect(layout.frame.minY - icon.maxY == 3)
        #expect(visible.contains(layout.frame))
        #expect(layout.cardFrame(at: 0).minY == layout.cardFrame(at: 2).minY)
        #expect(layout.cardFrame(at: 0).maxX < layout.cardFrame(at: 1).minX)
        #expect(placement.entranceOrigin(for: layout.frame, progress: 1)
                == CGPoint(x: layout.frame.minX, y: layout.frame.minY - 8))
    }

    @Test func testLeftAndRightDockPlacementLeaveAPathFromTheIcon() throws {
        let screen = CGRect(x: 1728, y: -200, width: 1200, height: 820)
        for edge in [PreviewPanelGeometry.DockEdge.left, .right] {
            let left = edge == .left
            let icon = CGRect(x: left ? 1732 : 2870, y: 540, width: 54, height: 58)
            let visible = CGRect(x: left ? 1788 : 1728, y: -200, width: 1140, height: 794)
            let placement = PreviewPanelGeometry.Placement(anchor: icon, screen: screen, visibleFrame: visible)
            let layout = try #require(PreviewPanelGeometry.layout(count: 30, placement: placement, scale: 1.5))

            #expect(layout.edge == edge)
            #expect(!layout.horizontal)
            #expect(visible.contains(layout.frame))
            #expect((left ? layout.frame.minX - icon.maxX : icon.minX - layout.frame.maxX) == 3)
            #expect((layout.frame.minY...layout.frame.maxY).contains(icon.midY))
            #expect(layout.documentSize.height > layout.frame.height)
            #expect(layout.cardFrame(at: 0).minX == layout.cardFrame(at: 2).minX)
            #expect(placement.entranceOrigin(for: layout.frame, progress: 1)
                    == CGPoint(x: layout.frame.minX + (left ? -8 : 8), y: layout.frame.minY))
        }
    }

    @Test func testAutoHiddenDockUsesNearestEdgeAndKeepsCaptureWithinScreen() throws {
        let screen = CGRect(x: 0, y: 0, width: 380, height: 240)
        let visible = CGRect(x: 0, y: 0, width: 380, height: 216)
        let icon = CGRect(x: 136, y: 0, width: 108, height: 90)
        let placement = PreviewPanelGeometry.Placement(anchor: icon, screen: screen, visibleFrame: visible)
        let layout = try #require(PreviewPanelGeometry.layout(count: 60, placement: placement, scale: 1.5))

        #expect(layout.edge == .bottom)
        #expect(layout.frame.height == 123)
        #expect(visible.contains(layout.frame))
        #expect(layout.documentSize.width > layout.frame.width)
        #expect(layout.thumbnailPixelSize(backingScale: 2) == CGSize(width: 608, height: 150))
    }

    @Test func testOnlyVisibleCardsAndOneNeighborOnEachSideAreCandidates() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let icon = CGRect(x: 700, y: 2, width: 56, height: 56)
        let placement = PreviewPanelGeometry.Placement(anchor: icon, screen: screen, visibleFrame: screen)
        let layout = try #require(PreviewPanelGeometry.layout(count: 500, placement: placement, scale: 1))
        let start = layout.cardFrame(at: 20).minX + 8
        let end = layout.cardFrame(at: 22).maxX - 8
        let viewport = CGRect(x: start, y: 0, width: end - start, height: layout.frame.height)

        #expect(layout.candidateIndices(in: viewport) == [20, 21, 22, 19, 23])
        #expect(layout.candidateIndices(in: .zero) == [])
    }

    @Test func testEachImageModePreservesItsAlignmentAndScaling() {
        let image = CGSize(width: 200, height: 200)
        let bounds = CGRect(x: 10, y: 20, width: 140, height: 80)

        #expect(PreviewPanelGeometry.imageFrame(image: image, in: bounds, mode: .scaleLeft) == CGRect(x: 10, y: 20, width: 80, height: 80))
        #expect(PreviewPanelGeometry.imageFrame(image: image, in: bounds, mode: .scaleRight) == CGRect(x: 70, y: 20, width: 80, height: 80))
        #expect(PreviewPanelGeometry.imageFrame(image: image, in: bounds, mode: .scaleCenter) == CGRect(x: 40, y: 20, width: 80, height: 80))
        #expect(PreviewPanelGeometry.imageFrame(image: image, in: bounds, mode: .scaleFill) == CGRect(x: 10, y: -10, width: 140, height: 140))
        #expect(PreviewPanelGeometry.imageFrame(image: image, in: bounds, mode: .stretchFill) == bounds)
    }
}
