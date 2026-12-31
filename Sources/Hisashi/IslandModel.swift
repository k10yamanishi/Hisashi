import SwiftUI
import Observation

/// 開いたノッチに並べる欄
enum NotchWidget: String, CaseIterable, Identifiable {
    case music, calendar, files, memo, pomodoro, clipboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: "音楽"
        case .calendar: "カレンダー"
        case .files: "ファイル"
        case .memo: "メモ"
        case .pomodoro: "ポモドーロ"
        case .clipboard: "クリップボード"
        }
    }

    var symbol: String {
        switch self {
        case .music: "music.note"
        case .calendar: "calendar"
        case .files: "tray.full"
        case .memo: "note.text"
        case .pomodoro: "timer"
        case .clipboard: "doc.on.clipboard"
        }
    }

    /// 開いたときの欄の幅（初期値）
    var defaultWidth: CGFloat {
        switch self {
        case .music: 290
        case .calendar: 310
        case .files: 250
        case .memo: 270
        case .pomodoro: 240
        case .clipboard: 250
        }
    }

    /// 設定で変えられる幅の範囲（カレンダーは1週間分の帯が入る幅が下限）
    var widthRange: ClosedRange<CGFloat> {
        switch self {
        case .music: 220...420
        case .calendar: 290...420
        case .files: 180...420
        case .memo: 150...480
        case .pomodoro: 220...360
        case .clipboard: 180...420
        }
    }
}

/// 画面ごとの島の状態（開いているか・カーソルが乗っているか・その画面のノッチの大きさ）。
/// 曲やメモなどの中身は IslandModel にあり、全部の島で共通
@Observable
final class IslandState {
    let model: IslandModel
    var notch: NotchMetrics
    var expanded = false
    /// 開いた回数
    var openCount = 0
    /// 閉じた島が押されている（クリックの手応え用）
    var pressed = false
    /// 閉じた島にカーソルが乗っている（開く直前のふくらみ用）
    var hovering = false
    /// ファイルをこの島の上にドラッグしている最中
    var dropTargeted = false
    /// 島が見えているか（画面を移るときに、いったん縮んで消える）
    var shown = true

    init(model: IslandModel, notch: NotchMetrics) {
        self.model = model
        self.notch = notch
    }

    /// 閉じているときに左右へはみ出す幅（再生中のみ）
    var sideWidth: CGFloat { notch.height + 12 }

    var collapsedSize: CGSize {
        if model.showsCollapsedMusic || model.showsCollapsedPomodoro {
            return CGSize(width: notch.width + sideWidth * 2, height: notch.height)
        }
        return CGSize(width: notch.width, height: notch.height)
    }

    var currentSize: CGSize { expanded ? model.expandedSize : collapsedSize }
}

@Observable
final class IslandModel {

    /// 開き方。false：クリックか2本指の下スワイプで開く／true：カーソルを乗せるだけで開く
    var openOnHover = UserDefaults.standard.bool(forKey: "openOnHover") {
        didSet { UserDefaults.standard.set(openOnHover, forKey: "openOnHover") }
    }
    /// 出すディスプレイ："mouse"（カーソルのある画面・初期設定）／"auto"（ノッチのある画面）／"all"（すべて）／ディスプレイの UUID
    var displayChoice = UserDefaults.standard.string(forKey: "displayChoice") ?? "mouse" {
        didSet {
            UserDefaults.standard.set(displayChoice, forKey: "displayChoice")
            onDisplayChange?()
        }
    }
    @ObservationIgnored var onDisplayChange: (() -> Void)?
    let music = MusicMonitor()
    let calendar = CalendarMonitor()
    let shelf = FileShelf()
    let notes = NoteStore()
    let pomodoro = Pomodoro()
    let clipboard = ClipboardHistory()

    // MARK: - 欄の並び順と表示（設定画面で編集）

    private(set) var widgetOrder: [NotchWidget]
    private(set) var hiddenWidgets: Set<NotchWidget>
    private(set) var widgetWidths: [NotchWidget: CGFloat]

    init() {
        let saved = (UserDefaults.standard.stringArray(forKey: "widgetOrder") ?? []).compactMap(NotchWidget.init(rawValue:))
        // 保存に無い欄（新しく増えた欄など）は末尾に足す
        widgetOrder = saved + NotchWidget.allCases.filter { !saved.contains($0) }
        hiddenWidgets = Set((UserDefaults.standard.stringArray(forKey: "hiddenWidgets") ?? []).compactMap(NotchWidget.init(rawValue:)))
        let savedWidths = UserDefaults.standard.dictionary(forKey: "widgetWidths") as? [String: Double] ?? [:]
        widgetWidths = [:]
        for (key, value) in savedWidths {
            if let w = NotchWidget(rawValue: key) {
                widgetWidths[w] = min(max(CGFloat(value), w.widthRange.lowerBound), w.widthRange.upperBound)
            }
        }
        // メモ欄は初期設定では表示しない（設定画面でオンにすると出る）
        if !UserDefaults.standard.bool(forKey: "memoDefaultApplied") {
            hiddenWidgets.insert(.memo)
            UserDefaults.standard.set(hiddenWidgets.map(\.rawValue), forKey: "hiddenWidgets")
            UserDefaults.standard.set(true, forKey: "memoDefaultApplied")
        }
        // ポモドーロとクリップボードの欄も、初めは表示しない
        if !UserDefaults.standard.bool(forKey: "v3DefaultApplied") {
            hiddenWidgets.formUnion([.pomodoro, .clipboard])
            UserDefaults.standard.set(hiddenWidgets.map(\.rawValue), forKey: "hiddenWidgets")
            UserDefaults.standard.set(true, forKey: "v3DefaultApplied")
        }
        clipboard.setActive(!hiddenWidgets.contains(.clipboard))
        fitWidths()
    }

    func width(_ w: NotchWidget) -> CGFloat { widgetWidths[w] ?? w.defaultWidth }

    /// 開いた島の中身の幅の上限。島を置く枠（IslandController.panelSize）からはみ出すと島の位置がずれるため、
    /// 両端の反り（14×2）と影の分を残して、この幅に収める
    static let maxExpandedWidth: CGFloat = IslandController.panelSize.width - 40

    /// 区切り線を含めた、表示している欄の幅の合計
    private var totalWidth: CGFloat {
        visibleWidgets.map(width).reduce(0, +) + CGFloat(max(visibleWidgets.count - 1, 0))
    }

    /// この欄に設定できる幅の上限（ほかの欄と合わせて島の最大の幅に収まる範囲）
    func maxWidth(for w: NotchWidget) -> CGFloat {
        let others = totalWidth - (isShown(w) ? width(w) : 0) - (isShown(w) ? 0 : -1)
        return min(w.widthRange.upperBound, max(w.widthRange.lowerBound, Self.maxExpandedWidth - others))
    }

    func setWidth(_ w: NotchWidget, _ value: CGFloat) {
        widgetWidths[w] = min(max(value.rounded(), w.widthRange.lowerBound), maxWidth(for: w))
        saveWidths()
    }

    /// 幅の合計が島の最大の幅を超えていたら、余裕の大きい欄から順に縮めて収める
    private func fitWidths() {
        var overflow = totalWidth - Self.maxExpandedWidth
        guard overflow > 0 else { return }
        for w in visibleWidgets.sorted(by: { width($0) - $0.widthRange.lowerBound > width($1) - $1.widthRange.lowerBound }) {
            guard overflow > 0 else { break }
            let cut = min(overflow, width(w) - w.widthRange.lowerBound)
            if cut > 0 { widgetWidths[w] = width(w) - cut; overflow -= cut }
        }
        saveWidths()
    }

    func resetWidths() {
        widgetWidths = [:]
        saveWidths()
    }

    private func saveWidths() {
        let dict = Dictionary(uniqueKeysWithValues: widgetWidths.map { ($0.key.rawValue, Double($0.value)) })
        UserDefaults.standard.set(dict, forKey: "widgetWidths")
    }

    var visibleWidgets: [NotchWidget] { widgetOrder.filter { !hiddenWidgets.contains($0) } }

    func isShown(_ w: NotchWidget) -> Bool { !hiddenWidgets.contains(w) }

    func setShown(_ w: NotchWidget, _ shown: Bool) {
        if shown { hiddenWidgets.remove(w) } else { hiddenWidgets.insert(w) }
        if w == .clipboard { clipboard.setActive(shown) }
        UserDefaults.standard.set(hiddenWidgets.map(\.rawValue), forKey: "hiddenWidgets")
        if shown { fitWidths() }
    }

    /// ドラッグした欄を、落とした先の欄の位置へ移す
    func move(_ w: NotchWidget, to target: NotchWidget) {
        guard w != target, let from = widgetOrder.firstIndex(of: w),
              let to = widgetOrder.firstIndex(of: target) else { return }
        widgetOrder.remove(at: from)
        widgetOrder.insert(w, at: to)
        UserDefaults.standard.set(widgetOrder.map(\.rawValue), forKey: "widgetOrder")
    }

    /// 並び順を1つ前（-1）／後ろ（+1）へ
    func move(_ w: NotchWidget, by offset: Int) {
        guard let i = widgetOrder.firstIndex(of: w) else { return }
        let j = i + offset
        guard widgetOrder.indices.contains(j) else { return }
        widgetOrder.swapAt(i, j)
        UserDefaults.standard.set(widgetOrder.map(\.rawValue), forKey: "widgetOrder")
    }

    // MARK: - サイズ

    /// 展開時のサイズ（表示している欄の幅の合計）
    var expandedSize: CGSize {
        return CGSize(width: min(max(totalWidth, 360), Self.maxExpandedWidth), height: 166)
    }


    /// 閉じた状態でも曲を出すか
    var showsCollapsedMusic: Bool { music.track != nil && isShown(.music) }

    /// 閉じた状態でポモドーロの残り時間を出すか（始めてから。曲より優先）
    var showsCollapsedPomodoro: Bool { pomodoro.isActive && isShown(.pomodoro) }

}
