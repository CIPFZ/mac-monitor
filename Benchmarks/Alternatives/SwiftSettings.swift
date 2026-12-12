import SwiftUI

struct SettingsView: View {
    let store: MonitorStore

    var body: some View {
        @Bindable var prefs = store.preferences
        Form {
            Section(store.preview ? "通用 · 模拟数据" : "通用") {
                login.background(SlimScrollerAnchor())
                Picker("面板刷新间隔", selection: $prefs.interval) {
                    ForEach(Preferences.intervals, id: \.self) { seconds in
                        Text("\(seconds) 秒").tag(seconds)
                    }
                }
                Picker("外观", selection: $prefs.theme) {
                    ForEach(Theme.allCases, id: \.self) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }
            }
            Section("显示的磁盘") {
                if store.volumeFailure {
                    Button("重新读取磁盘") { store.refreshVolumes() }
                } else if store.volumes.isEmpty {
                    Text("暂无可显示的磁盘").foregroundStyle(.secondary)
                } else {
                    ForEach(store.volumes) { volume in
                        Toggle(isOn: Binding(get: { prefs.shows(volume) },
                                             set: { prefs.show(volume, $0) })) {
                            Label {
                                Text(volume.name).lineLimit(1).truncationMode(.middle)
                            } icon: {
                                Image(systemName: volume.path == "/" ? "internaldrive" : "externaldrive")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .help("\(volume.name)  \(volume.path)")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(width: 460)
        .frame(minHeight: 345, idealHeight: 370, maxHeight: .infinity)
        .onAppear { store.login.reload() }
    }

    @ViewBuilder private var login: some View {
        let model = store.login
        VStack(alignment: .leading, spacing: 6) {
            if model.status == .pending {
                HStack {
                    Text("登录时自动启动")
                    Spacer()
                    Button("取消注册") { Task { await model.apply(false) } }
                        .disabled(model.busy)
                }
                HStack {
                    Text("等待系统批准").foregroundStyle(.secondary)
                    Button("打开登录项设置…") { model.openSettings() }.buttonStyle(.link)
                        .disabled(model.busy)
                }.font(.callout)
            } else {
                Toggle("登录时自动启动", isOn: Binding(
                    get: { model.status == .enabled },
                    set: { enabled in Task { await model.apply(enabled) } }
                ))
                .disabled(model.busy || model.status == .unavailable)
            }
            if model.failed || model.status == .unavailable {
                HStack {
                    Text(model.status == .unavailable ? "暂时无法读取登录项" : "无法更改登录项，请重试")
                        .foregroundStyle(.secondary)
                    if model.status == .unavailable {
                        Button("打开登录项设置…") { model.openSettings() }.buttonStyle(.link)
                    }
                    Button("重新读取") { model.reload() }.buttonStyle(.link).fixedSize()
                }.font(.callout)
            }
        }
    }
}
struct SlimScrollerAnchor: NSViewRepresentable {
    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let scroll = enclosingScrollView,
                  let original = scroll.verticalScroller, !(original is SlimScroller) else { return }
            scroll.verticalScroller = SlimScroller(frame: original.frame)
            scroll.autohidesScrollers = true
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}
}
