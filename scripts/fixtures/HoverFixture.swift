import AppKit

@MainActor
final class Fixture: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    var renameSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in self?.windows.last?.title = "DockPreview AX Fixture — Window 2 renamed" }
        source.resume()
        renameSignal = source
        let args = ProcessInfo.processInfo.arguments
        let origin: CGPoint
        if args.contains("--secondary"), let secondary = NSScreen.screens.dropFirst().first {
            origin = secondary.frame.origin
        } else {
            origin = .zero
        }
        if args.contains("--cover") {
            let coverOrigin = CGPoint(x: origin.x + 620, y: origin.y + 410)
            let cover = NSWindow(contentRect: CGRect(origin: coverOrigin, size: CGSize(width: 430, height: 285)),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            cover.setFrameOrigin(coverOrigin)
            cover.title = "DockPreview Cover Fixture"
            let field = NSTextField(string: "Keyboard focus")
            field.frame = CGRect(x: 24, y: 180, width: 350, height: 24)
            cover.contentView?.addSubview(field)
            windows.append(cover)
            cover.makeKeyAndOrderFront(nil)
            cover.makeFirstResponder(field)
            NSApp.activate()
            return
        }
        let count = args.contains("--single") ? 1 : 2
        let sameTitle = args.contains("--same-title")
        for index in 0..<count {
            let number = index + 1
            let windowOrigin = CGPoint(x: origin.x + CGFloat(120 + 520 * index), y: origin.y + 430)
            let window = NSWindow(contentRect: CGRect(origin: windowOrigin, size: CGSize(width: 390, height: 245)),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.setFrameOrigin(windowOrigin)
            window.title = sameTitle ? "DockPreview AX Fixture — Duplicate" : "DockPreview AX Fixture — Window \(number)"
            window.isReleasedWhenClosed = false
            let label = NSTextField(labelWithString: "DockPreview disposable test window \(number)")
            label.frame = CGRect(x: 24, y: 170, width: 305, height: 24)
            window.contentView?.addSubview(label)
            windows.append(window)
        }
        for window in windows.reversed() {
            window.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
enum LaunchFixture {
    @MainActor static func main() {
        let app = NSApplication.shared
        let fixture = Fixture()
        app.setActivationPolicy(.regular)
        app.delegate = fixture
        app.run()
    }
}
