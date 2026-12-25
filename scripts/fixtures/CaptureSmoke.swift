import AppKit
import CoreGraphics
import Foundation

@main @MainActor
struct CaptureSmoke {
    private static let samples = [
        (name: "Red", title: "DockPreview Capture Fixture Red", color: NSColor.red, channel: 0),
        (name: "Blue", title: "DockPreview Capture Fixture Blue", color: NSColor.blue, channel: 2)
    ]

    static func main() async {
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else { fail("Missing capture check mode") }

        // The independent probe also needs an AppKit WindowServer connection.
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        do {
            switch arguments[1] {
            case "preflight":
                preflight()
            case "fixture" where arguments.count == 3:
                try runFixture(app, ready: URL(fileURLWithPath: arguments[2]))
            case "verify" where arguments.count == 3:
                preflight()
                guard let pid = pid_t(arguments[2]), pid > 0 else { fail("Invalid fixture process ID") }
                try await verify(pid: pid)
            default:
                fail("Invalid capture check arguments")
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private static func preflight() {
        guard CGPreflightScreenCaptureAccess() else {
            fputs("SKIP: Screen Recording permission is unavailable to the capture check (exit 77).\n", stderr)
            exit(77)
        }
    }

    private static func runFixture(_ app: NSApplication, ready: URL) throws {
        let windows = samples.enumerated().map { index, sample in
            let size = index == 0 ? CGSize(width: 1240, height: 620) : CGSize(width: 240, height: 136)
            let origin = index == 0 ? CGPoint(x: 24, y: 285) : CGPoint(x: 24, y: 100)
            let rect = CGRect(origin: origin, size: size)
            let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.setFrameOrigin(rect.origin)
            window.title = sample.title
            window.backgroundColor = sample.color
            let view = NSView()
            view.wantsLayer = true
            view.layer?.backgroundColor = sample.color.usingColorSpace(.sRGB)?.cgColor
            window.contentView = view
            window.orderFrontRegardless()
            return window
        }
        try Data().write(to: ready)
        withExtendedLifetime(windows) { app.run() }
    }

    private static func verify(pid: pid_t) async throws {
        let capture = WindowCapture()
        let clock = ContinuousClock()
        let initialEnumerationStart = clock.now
        var windows = try await capture.windows(for: pid)
        for _ in 0..<8 where windows.count < samples.count {
            try await Task.sleep(for: .milliseconds(80))
            windows = try await capture.windows(for: pid)
        }
        print("Initial window enumeration \(milliseconds(initialEnumerationStart.duration(to: clock.now))) ms")
        guard windows.count == samples.count, windows.allSatisfy({ $0.pid == pid }) else {
            fail("Expected two windows belonging to the temporary fixture process, found \(windows.map(\.title))")
        }
        let bounds = CGSize(width: 160, height: 100)
        for sample in samples {
            guard let window = windows.first(where: { $0.title == sample.title }) else {
                fail("A temporary fixture window was missing from ScreenCaptureKit")
            }
            let screenshotStart = clock.now
            let image = try await capture.thumbnail(for: window, size: bounds)
            let screenshotTime = screenshotStart.duration(to: clock.now)
            verifyImage(image, window: window, bounds: bounds, channel: sample.channel)
            if sample.channel == 0 {
                let scale = NSScreen.screens.first?.backingScaleFactor ?? 1
                let displayPixels = CGSize(width: window.frame.width * scale, height: window.frame.height * scale)
                let peek = try await capture.peekImage(for: window, size: displayPixels)
                verifyImage(peek, window: window, bounds: displayPixels, channel: sample.channel)
                print("PASS: peek uses the display's \(scale)× backing scale")
            }
            capture.reset()
            let enumerationStart = clock.now
            windows = try await capture.windows(for: pid)
            let enumerationTime = enumerationStart.duration(to: clock.now)
            guard let current = windows.first(where: { $0.id == window.id && $0.title == sample.title }) else {
                fail("The same fixture window was missing after enumeration")
            }
            let cacheStart = clock.now
            let reused = try await capture.thumbnail(for: current, size: bounds)
            let cacheTime = cacheStart.duration(to: clock.now)
            guard reused === image else { fail("The same-size thumbnail was not reused after reset") }
            print("\(sample.name) window: first screenshot \(milliseconds(screenshotTime)) ms, "
                + "re-enumeration \(milliseconds(enumerationTime)) ms, cache read \(milliseconds(cacheTime)) ms")
        }
        print("PASS: captured both fixture windows and reused their thumbnails after reset.")
    }

    private static func verifyImage(_ image: CGImage, window: PreviewWindow, bounds: CGSize, channel: Int) {
        let scale = min(bounds.width / window.frame.width, bounds.height / window.frame.height)
        let expectedWidth = Int((window.frame.width * scale).rounded())
        let expectedHeight = Int((window.frame.height * scale).rounded())
        guard image.width == expectedWidth, image.height == expectedHeight else {
            fail("Expected \(expectedWidth)×\(expectedHeight) pixels, got \(image.width)×\(image.height)")
        }
        let center = CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1)
        guard let pixel = image.cropping(to: center), let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            fail("Could not sample the center pixel")
        }
        var rgba = [UInt8](repeating: 0, count: 4)
        rgba.withUnsafeMutableBytes { bytes in
            let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
                fail("Could not convert the sample pixel to RGBA")
            }
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let otherChannel = channel == 0 ? 2 : 0
        guard rgba[channel] >= 210, rgba[otherChannel] <= 45, rgba[1] <= 45, rgba[3] >= 220 else {
            fail("Unexpected fixture pixel \(rgba)")
        }
        print("Fixture capture \(image.width)×\(image.height), center RGBA \(rgba)")
    }

    private static func milliseconds(_ duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        let value = Double(seconds) * 1_000 + Double(attoseconds) / 1e15
        return String(format: "%.3f", value)
    }

    private static func fail(_ message: String) -> Never {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}
