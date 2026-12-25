# DockPreview 真实桌面集成验证

2026-11-24，macOS；最终 `build/DockPreview.app/Contents/MacOS/DockPreview` SHA-256：`014c4f3e0de706a9e3c12f85b2ed8933b1c36c6d6cda652a79564fb6b8b0b18f`。仅操作自建 fixture 与 DockPreview，不操作私人窗口。原 iDock 及 iDockTool 保持运行。

## 直接启动打包二进制

运行 `scripts/verify-hover.sh direct`，退出码 0。应用启动权限日志为 `accessibility=true, screenCapture=true`，属于继承已授权宿主的测试上下文。

- 实际悬停 fixture Dock 图标，命中目标并显示恰好两张具名窗口卡片；鼠标移开时确认仍显示的面板消失，再次悬停恢复。
- 指针保持不动时，向已校验的自建 fixture 发 SIGUSR1，第二窗改名；面板自动更新标题，证明本次实际通知及重枚举链路生效。AXPress 改名后的第二张卡片，fixture 的 `AXFocusedWindow` 与之匹配。
- 前台单窗 fixture 实际 Dock 点击，`AXMinimized` 从 false → true → false，恢复后焦点匹配。探针事件设置了 clickCount=1。
- 正常 `open build/DockPreview.app` 重开已运行应用，读回设置窗口。设置页包含启动、菜单栏、单窗口点击、窗口大小、语言、外观和显示模式。

## LaunchServices 冷启动

运行 `scripts/verify-hover.sh ls`，程序独立权限日志为 `accessibility=false, screenCapture=false`；观察到“允许辅助功能以预览 Dock 窗口”的权限 sheet。脚本报告 `BLOCKED` 并以退出码 2 停止，未代用户授权。因权限不足，独立 LaunchServices 身份下的悬停和选窗未完成验收；直接启动通过不代表此身份通过。

登录项以 LaunchServices 冷启动身份验证：在本程序的权限 sheet 选择“稍后”，不授权隐私权限。设置中自启动复选框从 0 切到 1，系统 `sfltool dumpbtm` 对本程序读回 `enabled, allowed`；立即切回 0，系统读回 `disabled, allowed`。初始系统查询没有匹配条目；还原后系统保留了 disabled 记录，因此开关状态已恢复，但记录并未消失。未更改其他登录项或批准系统权限。菜单栏图标开关未单独做真实系统状态验收。

## 清理与复验

两种模式均已关闭本轮创建的应用和 fixture，恢复原单窗偏好状态，探针恢复每次调用前的鼠标位置。结束时进程检查仅见原 iDock 和 iDockTool。系统输出曾提示 fixture 的 sandbox extension 创建失败，但直接模式的实际窗口、焦点和点击断言均通过。

复验入口：`scripts/verify-hover.sh direct` 或 `scripts/verify-hover.sh ls`。需要探针宿主具备辅助功能和屏幕录制权限；脚本为每次运行创建临时 fixture、按当前 Dock 布局定位并检查 AX 命中，保存/恢复测试偏好。`ls` 模式如遇权限 sheet 不作授权。最终包重新构建后须重新运行。
