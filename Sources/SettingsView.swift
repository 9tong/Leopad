import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var settings = Settings.shared
    let model: Model
    let applyTriggers: () -> Bool
    let pauseHotKey: () -> Void
    @State private var recording = false
    @State private var monitor: Any?
    @State private var hotKeyError = false
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var systemPinch = TrackpadPinch.systemPinchEnabled
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section(L("打开方式", "Opening")) {
                LabeledContent(L("快捷键", "Shortcut")) {
                    Button(recording ? L("请按下新的快捷键…", "Press a shortcut…") : settings.hotKey.label) { recording ? stop() : record() }
                }
                if hotKeyError { Text(L("这个快捷键已被其他 App 占用，请换一个。", "Another app already uses this shortcut. Choose a different one.")).foregroundStyle(.red).font(.callout) }
                Picker(L("四指或五指捏合", "Four or five finger pinch"), selection: $settings.pinch) {
                    Text(L("自动（系统手势关闭后启用）", "Automatic (when the system gesture is off)")).tag(PinchMode.auto)
                    Text(L("始终启用", "Always")).tag(PinchMode.always)
                    Text(L("关闭", "Off")).tag(PinchMode.off)
                }
                if settings.pinch != .off, systemPinch {
                    HStack {
                        Text(L("系统的“App”捏合手势目前是打开的，两者会冲突。请在“触控板 › 更多手势”里关闭它。",
                               "The system pinch gesture for Apps is on and conflicts with this one. Turn it off in Trackpad › More Gestures."))
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("打开触控板设置", "Open Trackpad Settings")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")!)
                        }
                    }
                }
                Toggle(isOn: $settings.pauseShowDesktop) {
                    Text(L("打开 Leopad 时暂停“显示桌面”手势", "Pause the Show Desktop gesture while Leopad is open"))
                    Text(L("张开手指就只会关闭 Leopad。Leopad 会临时关闭系统的这个手势，关闭后自动恢复。",
                           "Spreading your fingers then only closes Leopad. The system gesture is turned off for that time and restored when Leopad closes."))
                }
                Picker(L("触发角", "Hot corner"), selection: $settings.corner) {
                    Text(L("无", "None")).tag(HotCorner.none)
                    Text(L("左上角", "Top left")).tag(HotCorner.topLeft)
                    Text(L("右上角", "Top right")).tag(HotCorner.topRight)
                    Text(L("左下角", "Bottom left")).tag(HotCorner.bottomLeft)
                    Text(L("右下角", "Bottom right")).tag(HotCorner.bottomRight)
                }
                Toggle(L("登录时启动", "Open at login"), isOn: $login)
                if let loginError { Text(loginError).foregroundStyle(.red).font(.callout) }
            }
            Section(L("背景与玻璃", "Background and glass")) {
                BackgroundControls(choosePhoto: { model.choosePhoto() })
            }
            Section(L("外观", "Appearance")) {
                Picker(L("打开时显示", "Open on"), selection: $settings.startTab) {
                    Text(L("最近使用", "Recents")).tag(StartTab.recent)
                    Text(L("全部", "All")).tag(StartTab.all)
                }
                .disabled(!settings.showCategories)
                Stepper(L("每行 \(settings.cols) 个", "\(settings.cols) columns"), value: $settings.cols, in: 4...12)
                Stepper(L("每页 \(settings.rows) 行", "\(settings.rows) rows"), value: $settings.rows, in: 3...8)
                Toggle(L("显示“全部”和“最近使用”标签", "Show the All and Recents tabs"), isOn: $settings.showCategories)
                Toggle(L("保留程序坞和菜单栏", "Keep the Dock and menu bar visible"), isOn: $settings.showDock)
                Picker(L("语言", "Language"), selection: $settings.language) {
                    Text(L("跟随系统", "System")).tag(AppLanguage.system)
                    Text("简体中文").tag(AppLanguage.zh)
                    Text("English").tag(AppLanguage.en)
                }
            }
            Section(L("搜索与布局", "Search and layout")) {
                Picker(L("网页搜索引擎", "Web search engine"), selection: $settings.engine) {
                    ForEach(WebEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Button(L("恢复默认布局…", "Reset Layout…"), role: .destructive) { confirmReset = true }
                    .confirmationDialog(L("恢复默认布局？你的文件夹和排序会丢失。", "Reset the layout? Your folders and order will be lost."), isPresented: $confirmReset) {
                        Button(L("恢复默认", "Reset"), role: .destructive) { model.resetLayout() }
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 640)
        .onChange(of: settings.pinch) { _ = applyTriggers() }
        .onChange(of: settings.corner) { _ = applyTriggers() }
        .onChange(of: settings.cols) { model.applyGrid() }
        .onChange(of: settings.rows) { model.applyGrid() }
        .onChange(of: login) { setLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            systemPinch = TrackpadPinch.systemPinchEnabled
        }
        .onDisappear { if recording { stop() } }
    }

    private func setLogin() {
        guard login != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if login { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
            login = SMAppService.mainApp.status == .enabled
        }
    }

    private func record() {
        recording = true
        pauseHotKey()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop() }
            else if let k = HotKey(event: e) { settings.hotKey = k; stop() }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hotKeyError = !applyTriggers()
    }
}
