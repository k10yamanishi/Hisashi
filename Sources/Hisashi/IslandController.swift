import AppKit
import SwiftUI

/// 1つの画面に出す島（パネル1枚と、その開閉のさばき）
final class IslandController {
    let state: IslandState
    private(set) var screen: NSScreen
    private let panel: NotchPanel
    private var model: IslandModel { state.model }

    /// パネル全体の大きさ（展開時の最大サイズ + 影の余白）
    static let panelSize = CGSize(width: 1300, height: 260)

    init(model: IslandModel, screen: NSScreen) {
        self.screen = screen
        state = IslandState(model: model, notch: NotchMetrics.from(screen))
        panel = NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar + 1 // メニューバーより上
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: IslandView(island: state))
        position()
        panel.orderFrontRegardless()
    }

    /// この島を片付ける（画面を外したとき・表示場所を変えたとき）
    func close() {
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        panel.contentView = nil
    }

    /// 画面を移っている途中（消えて、現れるまで）
    private(set) var isTransitioning = false

    /// 別の画面へ移す。animated なら、今の画面で縮んで消えてから、移った先で出てくる
    func move(to s: NSScreen, animated: Bool = false) {
        guard animated else {
            screen = s
            if state.expanded { setExpanded(false) }
            state.notch = NotchMetrics.from(s)
            position()
            return
        }
        guard !isTransitioning else { return }
        isTransitioning = true
        if state.expanded { setExpanded(false) }
        state.hovering = false
        withAnimation(.easeIn(duration: 0.16)) { state.shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self else { return }
            self.screen = s
            self.state.notch = NotchMetrics.from(s)
            self.position()
            // 移っている間にミッションコントロールが始まっていたら、しまったままにする
            if !self.hiddenForMissionControl {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { self.state.shown = true }
            }
            // 出きってから、次の移動を受け付ける
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.isTransitioning = false }
        }
    }

    /// ミッションコントロール中でしまっているか
    private(set) var hiddenForMissionControl = false

    /// ミッションコントロールが始まったら上の縁へしまい、終わったら弾ませて出す
    func setMissionControl(_ active: Bool) {
        guard hiddenForMissionControl != active else { return }
        hiddenForMissionControl = active
        if active {
            if state.expanded { setExpanded(false) }
            state.hovering = false
            state.pressed = false
            panel.ignoresMouseEvents = true // 仮想デスクトップの操作のじゃまをしない
            withAnimation(.easeIn(duration: 0.16)) { state.shown = false }
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { state.shown = true }
        }
    }

    /// 作ったばかりの島を、弾ませて出す
    func appear() {
        state.shown = false
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { self?.state.shown = true }
        }
    }

    /// 画面の大きさが変わったときなどに置き直す
    func refresh(screen s: NSScreen) {
        screen = s
        state.notch = NotchMetrics.from(s)
        position()
    }

    private func position() {
        let f = screen.frame
        let size = Self.panelSize
        panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    // MARK: - 開く・閉じる

    private var enterTime: Date?
    private var leaveTime: Date?
    private var wasButtonDown = false
    private var dragBoardAtDown = 0
    private var pressStartedOutside = false

    /// カーソルを乗せてから開くまでの待ち時間（メニューバーへ向かう途中で開かないように）。クリックならすぐ開く
    private let openDelay: TimeInterval = 0.28
    /// 離れてから閉じるまでの猶予（少しはみ出しても閉じないように）
    private let closeDelay: TimeInterval = 0.4
    /// 島から大きく離れたときは早めに閉じる
    private let farCloseDelay: TimeInterval = 0.12

    /// マウス位置を見て、開く・閉じるを決める（30回/秒）
    func updateHover() {
        // ミッションコントロール中は何もしない（マウスも受け付けない）
        guard !hiddenForMissionControl else { return }
        let size = state.currentSize
        let f = screen.frame
        // 開いている間は少し余裕を持たせる
        let pad: CGFloat = state.expanded ? 14 : 6
        // 上は画面の外まで広げる（カーソルを画面上端に押し当てたとき y == maxY になり、
        // NSRect.contains は上端を含まないため判定から漏れていた）
        let rect = NSRect(x: f.midX - size.width / 2 - pad, y: f.maxY - size.height - pad,
                          width: size.width + pad * 2, height: size.height + pad + 20)
        var inside = rect.contains(NSEvent.mouseLocation)
        let buttonDown = NSEvent.pressedMouseButtons & 1 != 0

        // ボタンを押した瞬間の状態を覚えておく
        let dragBoard = NSPasteboard(name: .drag).changeCount
        if buttonDown && !wasButtonDown {
            dragBoardAtDown = dragBoard
            pressStartedOutside = !inside
        }
        // ファイルなどをドラッグ＆ドロップしている最中か（押したあとにドラッグ用の内容が変わった）
        let isFileDrag = buttonDown && dragBoard != dragBoardAtDown
        // ノッチの外で押したまま入ってきた（ウィンドウの移動や範囲選択など）ときは、ノッチは反応しない。
        // ここでマウスを受け付けると、ウィンドウの移動が途中で止まってしまう
        if buttonDown && pressStartedOutside && !isFileDrag && !model.shelf.isDraggingOut {
            inside = false
        }

        // ファイルを持ち出している間は、ボタンを離すまで開いたままにする（持ち出した島だけ）
        if model.shelf.isDraggingOut {
            if !buttonDown { model.shelf.isDraggingOut = false } else if state.expanded { inside = true }
        }

        // 閉じた島の上でボタンを押した瞬間（＝クリック）
        let clicked = inside && buttonDown && !wasButtonDown && !state.expanded
        wasButtonDown = buttonDown

        // 開いている島は、設定画面を開いている間と付箋を書いている間は閉じない
        let keepOpen = inside || (state.expanded && (SettingsWindow.shared.isVisible || model.notes.isEditing))

        let now = Date()
        if clicked {
            // へこんでから開く
            state.pressed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                self.state.pressed = false
                self.setExpanded(true)
            }
        }

        if keepOpen {
            leaveTime = nil
            if !state.expanded {
                if enterTime == nil { enterTime = now }
                if !state.hovering { state.hovering = true }
                // ファイルをドラッグして来たときはすぐ開く
                // 「乗せるだけで開く」設定のときだけ、待ち時間で開く
                if (isFileDrag && !state.pressed)
                    || (model.openOnHover && !closedBySwipe && now.timeIntervalSince(enterTime!) >= openDelay) {
                    setExpanded(true)
                }
            }
        } else {
            enterTime = nil
            closedBySwipe = false
            if state.hovering { state.hovering = false }
            if state.expanded {
                if leaveTime == nil { leaveTime = now }
                // 島の下へ大きく離れたら早めに閉じる
                let far = NSEvent.mouseLocation.y < f.maxY - size.height - 70
                if now.timeIntervalSince(leaveTime!) >= (far ? farCloseDelay : closeDelay) {
                    setExpanded(false)
                }
            }
        }
        // 変わったときだけ書き換える（毎回書き換えると、下のウィンドウの移動などが途中で止まることがある）
        if panel.ignoresMouseEvents != !inside {
            panel.ignoresMouseEvents = !inside
        }
    }

    /// 下向きスワイプの溜まった量
    private var swipeAmount: CGFloat = 0

    /// 上向きスワイプの移動量（開いた島の上で始めたスワイプの間だけ値が入る）
    private var closeSwipe: CGSize?
    /// スワイプで閉じたあと、カーソルが島から離れるまで（「乗せるだけで開く」設定ですぐ開き直さないように）
    private var closedBySwipe = false
    /// 開いた時刻
    private var openedAt = Date.distantPast

    /// 開いた島の上で、2本指で上へスワイプしたら閉じる
    private func handleCloseSwipe(_ e: NSEvent) {
        if e.phase == .began { closeSwipe = canStartCloseSwipe(e) ? .zero : nil }
        // 指を離したあとの惰性（phase が空）では閉じない
        guard var moved = closeSwipe, !e.phase.isEmpty else { return }
        moved.width += e.scrollingDeltaX
        moved.height += e.isDirectionInvertedFromDevice ? -e.scrollingDeltaY : e.scrollingDeltaY // 指を上へで増える
        closeSwipe = moved
        // 日付やメモを横にめくる動きでは閉じない
        if moved.height > 30 && moved.height > abs(moved.width) * 2 {
            closeSwipe = nil
            closedBySwipe = true
            setExpanded(false)
        } else if e.phase == .ended || e.phase == .cancelled {
            closeSwipe = nil
        }
    }

    /// 島の上で始まったスワイプか。中身があふれている一覧の上では、スクロールを優先する
    private func canStartCloseSwipe(_ e: NSEvent) -> Bool {
        // 開く動きの途中は中身の位置が定まらず、一覧の上かどうかを見分けられない
        guard Date().timeIntervalSince(openedAt) >= 0.4 else { return false }
        guard e.window == nil || e.window === panel, !model.shelf.isDraggingOut, let root = panel.contentView else { return false }
        let p = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        let size = state.currentSize
        guard abs(p.x - Self.panelSize.width / 2) <= size.width / 2, p.y >= Self.panelSize.height - size.height else { return false }
        func overScrollable(_ v: NSView) -> Bool {
            if let s = v as? NSScrollView, let doc = s.documentView,
               s.convert(s.bounds, to: nil).contains(p),
               doc.frame.height > s.contentView.bounds.height + 1 { return true }
            return v.subviews.contains(where: overScrollable)
        }
        return !overScrollable(root)
    }

    /// 閉じたノッチの上で、2本指で下へスワイプしたら開く。開いているときは、上へスワイプしたら閉じる
    func handleScroll(_ e: NSEvent) {
        if state.expanded, e.hasPreciseScrollingDeltas { handleCloseSwipe(e) } else { closeSwipe = nil }
        guard !state.expanded, state.hovering, e.hasPreciseScrollingDeltas else {
            swipeAmount = 0
            return
        }
        if e.phase == .began { swipeAmount = 0 }
        // 指の動きの向きにそろえる（ナチュラルスクロールなら deltaY > 0 が指を下へ）
        let fingerDown = e.isDirectionInvertedFromDevice ? e.scrollingDeltaY : -e.scrollingDeltaY
        swipeAmount = max(0, swipeAmount + fingerDown)
        if swipeAmount > 18 {
            swipeAmount = 0
            setExpanded(true)
        }
        if e.phase == .ended || e.phase == .cancelled { swipeAmount = 0 }
    }

    /// ほかのアプリをクリックしたとき：付箋を書いている途中で開いていたら閉じる
    func handleOutsideClick() {
        if state.expanded && model.notes.isEditing { setExpanded(false) }
    }

    func setExpanded(_ open: Bool) {
        guard state.expanded != open else { return }
        state.hovering = false
        if !open {
            // 閉じたら文字入力の受け付けをやめ、キー入力を元のアプリへ返す
            panel.makeFirstResponder(nil)
            model.notes.isEditing = false
            panel.resignKey()
        }
        if open {
            model.shelf.prune()
            state.openCount += 1
            openedAt = Date()
            model.calendar.selectToday() // 前に見ていた日ではなく、いつも今日から始める
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        // 開くときは少し弾ませ、閉じるときはすっと収める
        let animation: Animation = open
            ? .spring(response: 0.42, dampingFraction: 0.74)
            : .spring(response: 0.34, dampingFraction: 0.9)
        withAnimation(animation) { state.expanded = open }
    }
}
