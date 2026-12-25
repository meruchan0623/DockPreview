import AppKit
import ApplicationServices
import Carbon
import OSLog

@MainActor
enum Permissions {
    static func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

@main
@MainActor
enum DockPreviewApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = DockPreviewDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class DockPreviewDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences()
    private let access = DockAccess()
    private lazy var settings = SettingsWindow(preferences: preferences)
    private lazy var hover = HoverController(preferences: preferences, access: access, capture: WindowCapture(), panel: PreviewPanel(preferences: preferences))
    private var statusItem: NSStatusItem?
    private var openedForLogin = false
    private var permissionAlert: NSAlert?

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        openedForLogin = event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
            || event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let logger = Logger(subsystem: "local.dockpreview.app", category: "permissions")
        logger.notice("Startup permissions: accessibility=\(AXIsProcessTrusted(), privacy: .public), screenCapture=\(CGPreflightScreenCaptureAccess(), privacy: .public)")
        preferences.onChange = { [weak self] in self?.applyPreferences() }
        applyPreferences()
        hover.start()
        if !openedForLogin { showSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        access.setSingleWindowClickEnabled(preferences.togglesSingleWindowOnDockClick)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        hover.stop()
        access.stop()
    }

    private func applyPreferences() {
        NSApp.appearance = preferences.resolvedAppearance
        access.setSingleWindowClickEnabled(preferences.togglesSingleWindowOnDockClick)
        hover.dismiss()
        let settingsTitle = preferences.text("Settings…", "设置…", traditionalChinese: "設定…", japanese: "設定…")
        let quitTitle = preferences.text("Quit DockPreview", "退出 DockPreview", traditionalChinese: "結束 DockPreview", japanese: "DockPreview を終了")
        let menu = NSMenu()
        let open = menu.addItem(withTitle: settingsTitle, action: #selector(showSettings), keyEquivalent: ",")
        open.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        appItem.submenu = menu
        NSApp.mainMenu = mainMenu
        if preferences.showsMenuBarIcon {
            let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            statusItem = item
            let image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "DockPreview")
                ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: "DockPreview")
            image?.isTemplate = true
            item.button?.image = image
            item.button?.toolTip = "DockPreview"
            item.menu = menu.copy() as? NSMenu
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func showSettings() {
        let window = settings.show()
        guard !AXIsProcessTrusted(), permissionAlert == nil else { return }
        let alert = NSAlert()
        alert.messageText = preferences.text("Allow Accessibility to preview Dock windows", "允许辅助功能以预览 Dock 窗口", traditionalChinese: "允許輔助使用以預覽 Dock 視窗", japanese: "Dock のプレビューにアクセシビリティを許可")
        alert.informativeText = preferences.text("DockPreview uses Accessibility to identify the Dock icon under your pointer and bring the selected window forward.", "DockPreview 通过辅助功能识别鼠标下的 Dock 图标，并将选中的窗口切换到前台。", traditionalChinese: "DockPreview 透過輔助使用辨識游標下的 Dock 圖示，並將選取的視窗切換至前景。", japanese: "ポインタの下にある Dock アイコンを識別し、選択したウインドウを前面に出します。")
        alert.addButton(withTitle: preferences.text("Allow…", "前往授权…", traditionalChinese: "前往授權…", japanese: "許可する…"))
        alert.addButton(withTitle: preferences.text("Later", "稍后", traditionalChinese: "稍後", japanese: "あとで"))
        permissionAlert = alert
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.permissionAlert = nil
            if response == .alertFirstButtonReturn { Permissions.requestAccessibility() }
        }
    }
}
