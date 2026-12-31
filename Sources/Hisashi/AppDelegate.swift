import AppKit
import SwiftUI

/// ノッチの寸法（ポイント単位）
struct NotchMetrics {
    var width: CGFloat
    var height: CGFloat

    /// 内蔵ディスプレイのノッチ寸法を取得。ノッチが無い画面では疑似的な値を返す。
    static func from(_ screen: NSScreen) -> NotchMetrics {
        let top = screen.safeAreaInsets.top
        if top > 0,
           let left = screen.auxiliaryTopLeftArea?.width,
           let right = screen.auxiliaryTopRightArea?.width {
            return NotchMetrics(width: screen.frame.width - left - right, height: top)
        }
        // ノッチなし（外部ディスプレイ等）: メニューバーの高さで疑似ノッチ
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return NotchMetrics(width: 200, height: max(menuBar, 24))
    }
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = IslandModel()
    private var monitors: [Any] = []
    /// 画面ごとの島（「すべてのディスプレイ」のときは画面の数だけ、それ以外は1つ）
    private var islands: [IslandController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        rebuildIslands()

        // マウス位置でホバー判定（ノッチ外ではクリックを下のメニューバーへ通す）
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.updateHover() }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: handler) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { e in handler(e); return e }) {
            monitors.append(l)
        }
        // 付箋を書いている途中でも、ノッチの外（ほかのアプリ）をクリックしたら閉じる
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            self?.islands.forEach { $0.handleOutsideClick() }
        }) {
            monitors.append(g)
        }
        // ノッチの上で2本指で下にスワイプしたら開き、上にスワイプしたら閉じる
        let scroll: (NSEvent) -> Void = { [weak self] e in self?.islands.forEach { $0.handleScroll(e) } }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: scroll) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { e in scroll(e); return e }) {
            monitors.append(l)
        }

        // Finder からのドラッグ中はマウスイベントが届かないことがあるので、位置を定期的にも見る
        Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.updateHover() }

        // ミッションコントロール中は島をしまう（仮想デスクトップの並べ替えなどのじゃまにならないように）
        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            let active = Self.isMissionControlActive()
            self?.islands.forEach { $0.setMissionControl(active) }
        }

        // ディスプレイをつないだ・外した・解像度を変えたとき
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.rebuildIslands()
        }
        // 設定で出すディスプレイを変えたら作り直す
        model.onDisplayChange = { [weak self] in self?.rebuildIslands() }

        model.music.start()
        model.calendar.start()
    }

    private func updateHover() {
        // 「カーソルのあるディスプレイ」：閉じているときに、カーソルが別の画面へ行ったら移る
        if model.displayChoice == "mouse", let island = islands.first, !island.state.expanded, !island.isTransitioning,
           NSEvent.pressedMouseButtons == 0, let m = Self.mouseScreen(),
           Self.displayUUID(m) != Self.displayUUID(island.screen) {
            island.move(to: m, animated: true)
        }
        islands.forEach { $0.updateHover() }
    }

    /// ミッションコントロール中か。公式に知る方法が無いので、その間だけ Dock が出す
    /// 画面いっぱいの窓（レイヤー20＝Dock の高さ）があるかで見分ける。ふだんの Dock は画面いっぱいにはならない
    static func isMissionControlActive() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let screenSizes = NSScreen.screens.map { $0.frame.size }
        for w in list where (w[kCGWindowOwnerName as String] as? String) == "Dock"
            && (w[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.dockWindow)) {
            guard let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = b["Width"], let height = b["Height"] else { continue }
            if screenSizes.contains(where: { abs($0.width - width) < 1 && abs($0.height - height) < 1 }) { return true }
        }
        return false
    }

    /// 島を出す画面の一覧（設定による）
    private func targetScreens() -> [NSScreen] {
        if model.displayChoice == "all" { return NSScreen.screens }
        return Self.targetScreen().map { [$0] } ?? []
    }

    /// 出す画面に合わせて島をそろえる。同じ画面の島はそのまま使う（開いた状態などを保つ）
    private func rebuildIslands() {
        let screens = targetScreens()
        var keep: [IslandController] = []
        var rest = islands
        for s in screens {
            let uuid = Self.displayUUID(s)
            if let i = rest.firstIndex(where: { Self.displayUUID($0.screen) == uuid }) {
                let island = rest.remove(at: i)
                island.refresh(screen: s)
                keep.append(island)
            } else if model.displayChoice != "all", let island = rest.first {
                // 1つだけ出す設定なら、今の島を移す
                rest.removeFirst()
                island.move(to: s, animated: true)
                keep.append(island)
            } else {
                let island = IslandController(model: model, screen: s)
                island.appear()
                keep.append(island)
            }
        }
        rest.forEach { $0.close() }
        islands = keep
    }

    /// ノッチのある画面（なければメイン画面）
    static func notchScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    /// ディスプレイの番号（つなぎ直すと変わることがある）
    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// ディスプレイの UUID（つなぎ直しても変わらない。設定の保存に使う）
    static func displayUUID(_ screen: NSScreen) -> String? {
        guard let id = displayID(screen), let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// カーソルのある画面
    static func mouseScreen() -> NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) }
    }

    /// 設定で選んだ画面（「すべて」のときはカーソルのある画面）。
    /// 選んだディスプレイが外れているときは、ノッチのある画面に戻る
    static func targetScreen() -> NSScreen? {
        let choice = UserDefaults.standard.string(forKey: "displayChoice") ?? "mouse"
        switch choice {
        case "auto": return notchScreen()
        case "mouse", "all": return mouseScreen() ?? notchScreen()
        default: return NSScreen.screens.first { displayUUID($0) == choice } ?? notchScreen()
        }
    }
}
