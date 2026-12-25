# DockPreview

macOS 原生 Dock 窗口预览工具。将鼠标停在正在运行的应用图标上即可查看窗口缩略图，点击卡片会通过辅助功能前置所选窗口。底部 Dock 横向排列，侧边 Dock 纵向排列，窗口较多时可滚动。

基于 AppKit、SwiftUI、Accessibility 和 ScreenCaptureKit 构建，**零第三方依赖**。

![预览面板截图](evidence/preview-panel.png)

## 功能特性

- **Dock 悬停预览**：支持底部/侧边 Dock 自适应排列，窗口较多时平滑滚动。可配置显示延迟（默认 150ms）与消失延迟（默认 190ms），均支持 0–1000ms 选档。遵循 macOS「减少动态效果」设置。
- **原位置置前预览（Peek）**：在一张缩略图上停留 180ms，窗口快照会按所在显示器的像素密度在桌面原位置置前显示，当前应用继续接收键盘输入；离开卡片立即收起，点击卡片切换窗口。最小化、隐藏和其他桌面空间中的窗口沿用缩略图。可在设置中关闭。
- **单窗口点击最小化/恢复**：开启后，点击前台应用唯一标准窗口对应的 Dock 图标可最小化，再次点击恢复。
- **高度可定制**：
  - 窗口大小按 50%–200%（每 10% 一档）调整；
  - 五种窗口显示模式：等比缩放左对齐、右对齐、居中、等比裁剪填充、拉伸填充；
  - 外观跟随系统或指定浅色 / 深色；
  - 语言跟随系统或从九种语言中选择；
  - 菜单栏图标默认关闭（再次打开 `DockPreview.app` 即可回到设置，按 ⌘Q 退出）；
  - 通过 macOS [`SMAppService.mainApp`](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp) 管理开机自启动。

![设置窗口截图](evidence/settings.png)

## 环境要求

- macOS 14.0 或更新版本
- Swift 6 工具链（Xcode 16+）与对应 macOS SDK

## 构建与安装

```sh
git clone https://github.com/meruchan0623/DockPreview.git
cd DockPreview
./scripts/build-app.sh
```

产物生成在 `build/DockPreview.app`，可将其复制到 `/Applications/DockPreview.app` 并启动。

默认使用 ad-hoc 签名（`-`）。如需在重新构建后尽量保留 macOS 权限（辅助功能、屏幕录制），可通过 `CODESIGN_IDENTITY` 指定你自己的本地代码签名证书名称或 SHA-1 指纹：

```sh
CODESIGN_IDENTITY="Your Code Signing Identity" ./scripts/build-app.sh
```

首次运行后，按界面提示依次授予：
1. **辅助功能**：用于识别 Dock 图标和切换窗口。
2. **屏幕录制**：用于获取各窗口缩略图。

> 若系统提示重启应用，退出后重新打开即可。同一时刻运行两个 Dock 预览工具可能会同时显示两个面板。

图标源文件位于 `Packaging/DrawAppIcon.swift`，预览为 `Packaging/AppIcon.png`，打包脚本会将 `Packaging/AppIcon.icns` 一同签入应用。

## 测试与验证

```sh
./scripts/test.sh           # 窗口、设置与布局单元测试
./scripts/verify-panel.sh   # 原生面板与合成内容测试（覆盖迟到截图与滚动加载）
./scripts/verify-capture.sh # 单窗口捕获、像素、分辨率与缓存测试
./scripts/verify-hover.sh   # 真实桌面 Dock 悬停、置前、恢复与键盘焦点验收
```

- `verify-hover.sh` 需测试宿主已有辅助功能和屏幕录制权限；使用 `./scripts/verify-hover.sh installed` 可从 `/Applications/DockPreview.app` 冷启动验收。
- 有副屏时可加 `DOCKPREVIEW_TEST_SECONDARY=1`，验证全屏退场可加 `DOCKPREVIEW_TEST_FULLSCREEN=1`。

## 性能与开销控制

- 鼠标移动合并处理；首次打开预览达到显示延迟后才枚举窗口。窗口变化由选中应用的 AX 通知触发，注册在独立队列完成。
- 使用目标应用的普通窗口清单排除菜单栏等 WindowServer 表面，保留真正的无标题窗口。通过 [`SCContentFilter(desktopIndependentWindow:)`](https://developer.apple.com/documentation/screencapturekit/sccontentfilter/init(desktopindependentwindow:)) 仅请求视口内卡片及相邻各一张缩略图。
- 并发截图最多 2 张，重复请求合并；2 秒内按窗口身份和像素尺寸复用同一张图片。引擎缓存上限 48 张 / 24 MiB，面板仅保留视口及相邻卡片图像。切换应用后旧截图不会覆盖新卡片。
- 缩略图为悬停时的静态快照；受系统保护或暂不可捕获的窗口显示占位图。

## 许可证

本项目基于 [MIT License](LICENSE) 开源。
