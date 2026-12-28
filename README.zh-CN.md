<p align="center"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/hero.jpg"><img src="docs/hero.webp" alt="五片彩色玻璃扇叶展开，浮在一片白色空白 App 图标上方" width="100%"></picture></p>

# Leopad

[English](README.md)

全屏启动台，适用于 macOS 26 及以上版本（在 macOS 27.2 上开发和测试），界面使用系统的 Liquid Glass。

当前版本：0.1.0。目前只提供源代码，需要自己构建。

## 构建

用 Xcode 打开 `Leopad.xcodeproj` 运行，或者：

```bash
xcodebuild -project Leopad.xcodeproj -scheme Leopad -configuration Release -derivedDataPath build build
```

工程文件由 `project.yml` 生成，增删源文件后运行 `xcodegen`。

## 操作

| 操作 | 方式 |
| --- | --- |
| 打开或关闭 | ⌃⌥L（可改）、点击 App 或程序坞图标、触发角、四指或五指捏合、`leopad://toggle` |
| 翻页 | 双指左右滑动、鼠标拖动或滚轮、⌘← ⌘→、Page Up / Page Down、⌘1 到 ⌘9、点击圆点 |
| 选择和打开 | 方向键，回车；⌘回车在访达中显示 |
| 搜索 | 直接打字：App（支持拼音和首字母）、文件、计算、网页 |
| 整理 | 拖动排序，拖到屏幕边缘换页，叠放成文件夹，点文件夹标题改名；“所有”页搜索栏右侧的整理按钮会把后面的图标往前补满空位，可撤销 |
| 删除 | 长按图标或按住 ⌥ 进入抖动，点 ✕ 并确认，App 移到废纸篓 |
| 分类 | “全部”和“最近使用”两个标签 |
| 外观 | 右上角的按钮：桌面或照片背景、模糊、变暗、玻璃样式和染色 |
| 关闭 | Esc、点击空白处、张开手指（双指，或四指五指） |

## 限制

- **全局捏合手势**：macOS 没有公开的全局触控板手势接口，这里读取私有框架 MultitouchSupport（`Sources/Triggers.swift` 的 `TrackpadPinch`）。系统更新可能让它失效，上架 App Store 也需要移除它。使用前请先关闭系统“触控板 › 更多手势”里打开 App 的捏合手势。
- **“显示桌面”手势**：系统会在同一个张开手势上显示桌面。设置里可以打开“打开 Leopad 时暂停‘显示桌面’手势”（默认关闭），Leopad 会在打开期间通过未公开的 Dock 接口临时关闭系统的这个手势，关闭后恢复（`Sources/ShowDesktopPause.swift`）。如果 Leopad 意外退出，重新打开一次即可恢复。
- **背景模糊**使用未公开的窗口服务接口。
- **系统 Spotlight**：没有接口可以嵌入系统的 Spotlight 界面。文件搜索查询的是同一个索引；如果这台 Mac 关闭了索引，只能按文件名搜索。
- **系统 App** 不能删除。

## 代码

- `Layout.swift`：页面和文件夹的数据，纯值类型，有单元测试
- `Model.swift`：界面状态、搜索、删除
- `Pointer.swift`：点击、长按、拖拽；`Overlay.swift`：全屏窗口、键盘、滑动
- `Triggers.swift`：快捷键、触发角、捏合；`AppScanner.swift`：扫描 App 和文件搜索
- `Views.swift`、`SettingsView.swift`、`Background.swift`：界面
- `Label.swift`：预先画好的 App 名称，避免实时阴影拖慢翻页
- `SelfTest.swift`：仅 Debug，设置 `LEOPAD_SELFTEST=<输出目录>` 后自动操作真实窗口并检查结果

布局保存在 `~/Library/Application Support/Leopad/layout.json`。

## 许可证

[MIT](LICENSE)
