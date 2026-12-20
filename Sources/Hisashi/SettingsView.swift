import SwiftUI
import AppKit
import ServiceManagement

/// カレンダー設定のウィンドウ
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    /// 設定画面が開いているか（開いている間はノッチを開いたままにする）
    var isVisible: Bool { window?.isVisible ?? false }

    func show(model: IslandModel) {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 600),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: false
            )
            w.title = "Hisashi の設定"
            w.isReleasedWhenClosed = false
            // Dock に出ないアプリは前面に出られないことがあるので、通常のウィンドウより上に置く
            w.level = .floating
            w.contentView = NSHostingView(rootView: SettingsView(model: model))
            // 開いたノッチと重ならないよう、ノッチの下に出す
            if let screen = AppDelegate.targetScreen() {
                let f = screen.frame
                let size = w.frame.size
                let top = f.maxY - model.expandedSize.height - 40
                w.setFrameOrigin(NSPoint(x: f.midX - size.width / 2,
                                         y: max(screen.visibleFrame.minY, top - size.height)))
            } else {
                w.center()
            }
            window = w
        }
        // macOS 14 以降は activate の要求が通らないことがあるので、ウィンドウ自体も前に出す
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

struct SettingsView: View {
    let model: IslandModel
    private var calendar: CalendarMonitor { model.calendar }

    var body: some View {
        Form {
            Section {
                AudioStatusRow(audio: model.music.audio)
            } header: {
                Text("音に合わせた動き")
            } footer: {
                Text("再生中の曲の音を読み取り、バーとグラデーションを動かします。音は保存も送信もしません。macOS の「画面収録とシステムオーディオ録音」の許可が必要です。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("ディスプレイ", selection: Binding(
                    get: { model.displayChoice },
                    set: { model.displayChoice = $0 }
                )) {
                    Text("カーソルのあるディスプレイ").tag("mouse")
                    Text("ノッチのある画面").tag("auto")
                    Text("すべてのディスプレイ").tag("all")
                    Divider()
                    ForEach(DisplayOption.all(), id: \.uuid) { d in
                        Text(d.name).tag(d.uuid)
                    }
                    // 選んでいたディスプレイが今つながっていないとき
                    if !["auto", "mouse"].contains(model.displayChoice),
                       !DisplayOption.all().contains(where: { $0.uuid == model.displayChoice }) {
                        Text("つながっていないディスプレイ").tag(model.displayChoice)
                    }
                }
            } header: {
                Text("表示する場所")
            } footer: {
                Text("ノッチの無い画面では、メニューバーの真ん中に同じ形の島を出します。選んだディスプレイを外したときは、ノッチのある画面に戻ります。「カーソルのあるディスプレイ」では、カーソルを動かした先の画面へ島が移ります。「すべてのディスプレイ」では、つないでいる画面それぞれに島を出します。開き閉じは画面ごとで、中身は共通です。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("開き方", selection: Binding(
                    get: { model.openOnHover },
                    set: { model.openOnHover = $0 }
                )) {
                    Text("クリックか、2本指で下にスワイプ").tag(false)
                    Text("カーソルを乗せるだけ").tag(true)
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("ノッチの開き方")
            } footer: {
                Text("ファイルをドラッグして持ってきたときは、どちらでもすぐ開きます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(model.widgetOrder) { widget in
                    WidgetRow(model: model, widget: widget)
                }
                HStack {
                    Spacer()
                    Button("幅を元に戻す") { model.resetWidths() }
                }
            } header: {
                Text("ノッチに並べる欄")
            } footer: {
                Text("行をドラッグして並べ替えられます。上にあるものほど左に並びます。チェックを外した欄は表示されません。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Stepper("集中：\(model.pomodoro.focusMinutes) 分", value: Binding(
                    get: { model.pomodoro.focusMinutes }, set: { model.pomodoro.focusMinutes = $0 }), in: 5...90, step: 5)
                Stepper("休憩：\(model.pomodoro.shortMinutes) 分", value: Binding(
                    get: { model.pomodoro.shortMinutes }, set: { model.pomodoro.shortMinutes = $0 }), in: 1...30)
                Stepper("長い休憩：\(model.pomodoro.longMinutes) 分", value: Binding(
                    get: { model.pomodoro.longMinutes }, set: { model.pomodoro.longMinutes = $0 }), in: 5...60, step: 5)
            } header: {
                Text("ポモドーロ")
            } footer: {
                Text("集中を4回終えるごとに長い休憩になります。集中が終わると休憩は自動で始まり、休憩が終わったら止まります。動いている段階には、次の段階から反映されます。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Text("コピーした文字と画像を、最近の30件まで覚えます。Hisashi を終了すると消えます。パスワード管理アプリなど「残さない」印の付いたコピーと、Finder でコピーしたファイルは残しません。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("クリップボードの履歴")
            }

            Section {
                if calendar.calendars.isEmpty {
                    Text("カレンダーがありません").foregroundStyle(.secondary)
                }
                let groups = Dictionary(grouping: calendar.calendars, by: \.group)
                ForEach(groups.keys.sorted(), id: \.self) { group in
                    Text(group).font(.caption).foregroundStyle(.secondary)
                    ForEach(groups[group] ?? []) { item in
                        Toggle(isOn: Binding(
                            get: { calendar.isShown(item.id) },
                            set: { calendar.setShown(item.id, $0) }
                        )) {
                            HStack(spacing: 8) {
                                Circle().fill(Color(nsColor: item.color)).frame(width: 10, height: 10)
                                Text(item.name)
                            }
                        }
                    }
                }
            } header: {
                Text("表示するカレンダー")
            } footer: {
                Text("Google カレンダーは、システム設定 →「インターネットアカウント」で追加したアカウントのものが表示されます。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        
            Section {
                LoginItemRow()
            } header: {
                Text("起動")
            }

            Section {
                HStack {
                    Button("Hisashi を再起動") { AppControl.relaunch() }
                    Spacer()
                    Button("Hisashi を終了", role: .destructive) { NSApp.terminate(nil) }
                }
            } footer: {
                Text("許可を変えたあとは、再起動すると反映されます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 400, minHeight: 380)
    }
}

/// 欄1つ分の行。行全体をつかんでドラッグすると並べ替えられる
private struct WidgetRow: View {
    let model: IslandModel
    let widget: NotchWidget
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .help("ドラッグして並べ替え")
                Toggle(isOn: Binding(
                    get: { model.isShown(widget) },
                    set: { model.setShown(widget, $0) }
                )) {
                    Label(widget.title, systemImage: widget.symbol)
                }
                .toggleStyle(.checkbox)
                Spacer()
            }
            .contentShape(Rectangle())
            // 名前の行だけをつかめるようにする（幅のスライダーの操作と取り合わないように）
            .draggable(widget.rawValue) {
                Label(widget.title, systemImage: widget.symbol)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
            if model.isShown(widget) {
                HStack(spacing: 10) {
                    Text("幅").foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { Double(model.width(widget)) },
                            set: { model.setWidth(widget, CGFloat($0)) }
                        ),
                        // ほかの欄と合わせて島の最大の幅に収まるところまで
                        in: Double(widget.widthRange.lowerBound)...max(Double(model.maxWidth(for: widget)), Double(widget.widthRange.lowerBound) + 1)
                    )
                    Text("\(Int(model.width(widget)))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                .padding(.leading, 24)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        // 落とせる場所の目印
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.accentColor)
                .frame(height: 2)
                .offset(y: -6)
                .opacity(isTargeted ? 1 : 0)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, let dragged = NotchWidget(rawValue: raw) else { return false }
            withAnimation(.easeInOut(duration: 0.2)) { model.move(dragged, to: widget) }
            return true
        } isTargeted: { isTargeted = $0 }
    }
}

/// 音の読み取りの状態と、許可の案内
private struct AudioStatusRow: View {
    let audio: AudioLevelMonitor

    var body: some View {
        HStack {
            Image(systemName: audio.available ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(audio.available ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(audio.available ? "音を読み取れています"
                     : audio.permissionDenied ? "許可がないため、音を読み取れていません"
                     : "曲を再生すると読み取りを始めます")
                if audio.permissionDenied {
                    Text("許可したあと、下の「Hisashi を再起動」を押してください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if audio.permissionDenied {
                Button("システム設定を開く") { AudioLevelMonitor.openPrivacySettings() }
            }
        }
    }
}

/// アプリの再起動
enum AppControl {
    /// 少し待ってから同じアプリを開き直すよう頼んでおき、自分は終了する
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

/// 設定画面に並べるディスプレイ
struct DisplayOption {
    let uuid: String
    let name: String

    static func all() -> [DisplayOption] {
        NSScreen.screens.compactMap { s in
            guard let uuid = AppDelegate.displayUUID(s) else { return nil }
            let notch = s.safeAreaInsets.top > 0 ? "（ノッチあり）" : ""
            let size = "\(Int(s.frame.width))×\(Int(s.frame.height))"
            return DisplayOption(uuid: uuid, name: "\(s.localizedName)\(notch)  \(size)")
        }
    }
}

/// 「ログイン時に開く」のスイッチ。macOS の「ログイン項目」に Hisashi を登録・解除する
private struct LoginItemRow: View {
    @State private var status = SMAppService.mainApp.status
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("ログイン時に開く", isOn: Binding(
                get: { status == .enabled || status == .requiresApproval },
                set: { setEnabled($0) }
            ))
            if status == .requiresApproval {
                HStack {
                    Text("システム設定の「ログイン項目」で Hisashi を許可してください。")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("ログイン項目を開く") { SMAppService.openSystemSettingsLoginItems() }
                        .controlSize(.small)
                }
            }
            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.red)
            }
        }
        // システム設定で変えられたときにも合わせる
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
    }

    private func setEnabled(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            errorText = nil
        } catch {
            errorText = "設定できませんでした（\(error.localizedDescription)）。Hisashi を「アプリケーション」フォルダに入れてから試してください。"
        }
        status = SMAppService.mainApp.status
    }
}
