import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let preferences: Preferences
    private var window: NSWindow?

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    @discardableResult
    func show() -> NSWindow {
        preferences.refreshLoginItemStatus()
        let window = self.window ?? makeWindow()
        self.window = window
        updateWindow()
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func windowDidBecomeKey(_ notification: Notification) {
        preferences.refreshLoginItemStatus()
    }

    private func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView(
            preferences: preferences,
            updateWindow: { [weak self] in self?.updateWindow() },
            showLoginError: { [weak self] in self?.showLoginError() }
        ))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.center()
        return window
    }

    private func updateWindow() {
        window?.title = preferences.text("DockPreview Settings", "DockPreview 设置", traditionalChinese: "DockPreview 設定", japanese: "DockPreview 設定")
        window?.appearance = preferences.resolvedAppearance
    }

    private func showLoginError() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = preferences.text("Couldn’t change launch at login", "无法更改开机自启动", traditionalChinese: "無法變更開機自動啟動", japanese: "ログイン時の起動を変更できませんでした")
        alert.informativeText = preferences.text("Try again or review Login Items in System Settings.", "请重试，或检查系统设置中的登录项。", traditionalChinese: "請重試，或檢查系統設定中的登入項目。", japanese: "再試行するか、システム設定でログイン項目を確認してください。")
        alert.addButton(withTitle: preferences.text("OK", "确定", traditionalChinese: "確定", japanese: "OK"))
        alert.beginSheetModal(for: window)
    }
}

@MainActor
private struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    let updateWindow: () -> Void
    let showLoginError: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(
                preferences.text("Startup & Display", "启动与显示", traditionalChinese: "啟動與顯示", japanese: "起動と表示"),
                systemImage: "macwindow"
            )
            .font(.title3.weight(.semibold))

            HStack(alignment: .top, spacing: 18) {
                launchControls
                    .frame(maxWidth: .infinity, alignment: .leading)
                displayControls
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        .padding(20)
        .frame(minHeight: 254, alignment: .topLeading)
        .frame(width: 676)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: preferences.language) { updateWindow() }
        .onChange(of: preferences.appearance) { updateWindow() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            preferences.refreshLoginItemStatus()
        }
    }

    private var launchControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(
                    preferences.text("Launch at login", "开机自启动", traditionalChinese: "開機自動啟動", japanese: "ログイン時に起動"),
                    isOn: Binding(
                        get: { preferences.launchAtLoginRequested },
                        set: { requested in
                            do { try preferences.setLaunchAtLogin(requested) }
                            catch { showLoginError() }
                        }
                    )
                )
                if preferences.launchAtLoginStatus == .requiresApproval {
                    Button {
                        SMAppService.openSystemSettingsLoginItems()
                    } label: {
                        Text(preferences.text(
                            "Approve in System Settings",
                            "前往系统设置批准",
                            traditionalChinese: "前往系統設定核准",
                            japanese: "システム設定で許可"
                        ))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .padding(.leading, 20)
                }
            }
            Toggle(
                preferences.text("Show menu bar icon", "显示菜单栏图标", traditionalChinese: "顯示選單列圖示", japanese: "メニューバーにアイコンを表示"),
                isOn: $preferences.showsMenuBarIcon
            )
            Toggle(isOn: $preferences.showsWindowOnThumbnailHover) {
                Text(preferences.text("Peek at window on thumbnail hover", "悬停缩略图时置前预览",
                                      traditionalChinese: "停留在縮圖上時置前預覽", japanese: "サムネイルにカーソルを置いてウインドウをプレビュー"))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $preferences.togglesSingleWindowOnDockClick) {
                    Text(preferences.text("Click Dock icon to minimize or restore", "点击 Dock 栏图标最小化/恢复窗口", traditionalChinese: "按一下 Dock 圖示來最小化或還原視窗", japanese: "Dock アイコンのクリックで最小化・復元"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(preferences.text("Applies to apps with one window", "仅当 App 只有一个窗口时", traditionalChinese: "僅適用於只有一個視窗的 App", japanese: "ウインドウが1つのアプリのみ"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
        .toggleStyle(.checkbox)
        .padding(.top, 3)
    }

    private var displayControls: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 12) {
            settingRow(preferences.text("Preview delay", "显示延迟", traditionalChinese: "顯示延遲", japanese: "プレビューの表示遅延"), selection: $preferences.previewDelayMilliseconds) {
                ForEach(Preferences.previewDelayOptions, id: \.self) { milliseconds in
                    Text(verbatim: "\(milliseconds) ms").tag(milliseconds)
                }
            }
            settingRow(preferences.text("Dismissal delay", "消失延迟", traditionalChinese: "消失延遲", japanese: "非表示までの時間"), selection: $preferences.dismissalDelayMilliseconds) {
                ForEach(Preferences.dismissalDelayOptions, id: \.self) { milliseconds in
                    Text(verbatim: "\(milliseconds) ms").tag(milliseconds)
                }
            }
            settingRow(preferences.text("Window size", "窗口大小", traditionalChinese: "視窗大小", japanese: "ウインドウサイズ"), selection: $preferences.windowSizeScale) {
                ForEach(Preferences.windowSizeScales, id: \.self) { scale in
                    Text(sizeTitle(scale)).tag(scale)
                }
            }
            settingRow(preferences.text("Window title size", "窗口标题字号", traditionalChinese: "視窗標題字級", japanese: "ウインドウタイトルの文字サイズ"), selection: $preferences.titleFontSize) {
                ForEach(Preferences.titleFontSizes, id: \.self) { size in
                    Text(verbatim: "\(size) pt").tag(size)
                }
            }
            settingRow(preferences.text("Language", "语言", traditionalChinese: "語言", japanese: "言語"), selection: $preferences.language) {
                ForEach(Preferences.Language.allCases, id: \.self) { language in
                    Text(languageTitle(language)).tag(language)
                }
            }
            settingRow(preferences.text("Appearance", "外观", traditionalChinese: "外觀", japanese: "外観"), selection: $preferences.appearance) {
                ForEach(Preferences.Appearance.allCases, id: \.self) { appearance in
                    Text(appearanceTitle(appearance)).tag(appearance)
                }
            }
            settingRow(preferences.text("Window display mode", "窗口显示模式", traditionalChinese: "視窗顯示模式", japanese: "ウインドウ表示モード"), selection: $preferences.displayMode) {
                ForEach(Preferences.DisplayMode.allCases, id: \.self) { mode in
                    Text(modeTitle(mode)).tag(mode)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func settingRow<Value: Hashable, Items: View>(
        _ title: String,
        selection: Binding<Value>,
        @ViewBuilder items: () -> Items
    ) -> some View {
        GridRow {
            Text(title)
                .gridColumnAlignment(.trailing)
            Picker(title, selection: selection, content: items)
                .labelsHidden()
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 154, alignment: .leading)
        }
    }

    private func sizeTitle(_ scale: Double) -> String {
        if scale == 1 {
            return preferences.text("Default size", "默认大小", traditionalChinese: "預設大小", japanese: "デフォルト")
        }
        return scale.formatted(.percent.locale(Locale(identifier: preferences.language.localeIdentifier)))
    }

    private func languageTitle(_ language: Preferences.Language) -> String {
        switch language {
        case .system: return preferences.text("Follow system", "跟随系统", traditionalChinese: "跟隨系統", japanese: "システムに従う")
        case .english: return "English"
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .japanese: return "日本語"
        case .german: return "Deutsch"
        case .spanish: return "Español"
        case .french: return "Français"
        case .korean: return "한국어"
        case .portuguese: return "Português (Portugal)"
        }
    }

    private func appearanceTitle(_ appearance: Preferences.Appearance) -> String {
        switch appearance {
        case .automatic: return preferences.text("Automatic", "自动", traditionalChinese: "自動", japanese: "自動")
        case .light: return preferences.text("Light", "浅色", traditionalChinese: "淺色", japanese: "ライト")
        case .dark: return preferences.text("Dark", "深色", traditionalChinese: "深色", japanese: "ダーク")
        }
    }

    private func modeTitle(_ mode: Preferences.DisplayMode) -> String {
        switch mode {
        case .scaleLeft:
            return preferences.text("Scale & Align Left", "缩放 & 左对齐", traditionalChinese: "縮放 & 靠左對齊", japanese: "拡大縮小・左揃え")
        case .scaleRight:
            return preferences.text("Scale & Align Right", "缩放 & 右对齐", traditionalChinese: "縮放 & 靠右對齊", japanese: "拡大縮小・右揃え")
        case .scaleCenter:
            return preferences.text("Scale & Center", "缩放 & 居中", traditionalChinese: "縮放 & 置中", japanese: "拡大縮小・中央揃え")
        case .scaleFill:
            return preferences.text("Scale & Fill", "缩放 & 填充", traditionalChinese: "縮放 & 填滿", japanese: "拡大縮小・塗り足し")
        case .stretchFill:
            return preferences.text("Stretch & Fill", "拉伸 & 填充", traditionalChinese: "拉伸 & 填滿", japanese: "引き伸ばして表示")
        }
    }
}
