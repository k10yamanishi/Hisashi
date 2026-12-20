import SwiftUI

struct IslandView: View {
    let island: IslandState
    private var model: IslandModel { island.model }

    var body: some View {
        let size = island.currentSize
        // 上の角：本物のノッチのように外側へ反らせる「耳」。下の角：丸み
        let ear: CGFloat = island.expanded ? 14 : 6
        let bottom: CGFloat = island.expanded ? 30 : island.notch.height / 2.6

        ZStack(alignment: .top) {
            NotchShape(topRadius: ear, bottomRadius: bottom)
                .fill(Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 1)) // #000000

            Group {
                if island.expanded {
                    ExpandedContent(island: island)
                        .transition(.asymmetric(
                            insertion: .modifier(active: OpenEffect(progress: 0), identity: OpenEffect(progress: 1))
                                .animation(.smooth(duration: 0.3).delay(0.09)), // 形が広がってから中身を出す
                            removal: .modifier(active: OpenEffect(progress: 0), identity: OpenEffect(progress: 1))
                                .animation(.easeIn(duration: 0.12)) // 閉じるときは中身を先に消す
                        ))
                } else if model.showsCollapsedPomodoro {
                    CollapsedPomodoro(island: island)
                        .transition(.opacity.animation(.easeOut(duration: 0.2)))
                } else if model.showsCollapsedMusic {
                    CollapsedMusic(island: island)
                        .transition(.opacity.animation(.easeOut(duration: 0.2)))
                }
            }
            .padding(.horizontal, ear)
        }
        .frame(width: size.width + ear * 2, height: size.height)
        .clipShape(NotchShape(topRadius: ear, bottomRadius: bottom)) // 中身を島の形で切り抜く
        .background( // 影は切り抜きの外側に付ける
            NotchShape(topRadius: ear, bottomRadius: bottom)
                .fill(.black)
                .shadow(color: .black.opacity(island.expanded ? 0.5 : 0), radius: 18, y: 8)
        )
        // 押した瞬間は少しへこみ、カーソルが乗っている間（開く直前）は少しふくらむ
        .scaleEffect(island.pressed ? 0.95 : (island.hovering && !island.expanded ? 1.06 : 1), anchor: .top)
        .animation(.spring(response: 0.22, dampingFraction: 0.6), value: island.pressed)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: island.hovering)
        // 画面を移るとき：上の縁へ吸い込まれるように縮んで消え、移った先で弾んで出てくる
        .scaleEffect(x: island.shown ? 1 : 0.35, y: island.shown ? 1 : 0.2, anchor: .top)
        .opacity(island.shown ? 1 : 0)
        .blur(radius: island.shown ? 0 : 3)
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { island.dropTargeted },
            set: { island.dropTargeted = $0 }
        )) { providers in
            model.shelf.handleDrop(providers)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: model.music.track?.title)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: model.music.track == nil)
    }
}

/// 開くときに中身をぼかし＋縮小から立ち上げる
private struct OpenEffect: ViewModifier {
    var progress: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .blur(radius: (1 - progress) * 8)
            .scaleEffect(0.92 + 0.08 * progress, anchor: .top)
            .offset(y: (1 - progress) * -8)
    }
}

/// 上の両角が外へ反り、下の両角が丸い、ノッチの形
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let t = topRadius
        let b = min(bottomRadius, (r.height - t) , (r.width - 2 * t) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - 閉じているとき（ノッチの左右に小さく表示）

private struct CollapsedMusic: View {
    let island: IslandState
    private var model: IslandModel { island.model }

    var body: some View {
        let h = island.notch.height
        HStack(spacing: 0) {
            Artwork(image: model.music.artwork, size: h - 10, corner: 5)
                .frame(width: island.sideWidth)
            Spacer(minLength: island.notch.width)
            Equalizer(playing: model.music.track?.isPlaying ?? false, tint: model.music.accentColor,
                      levels: model.music.audio.available ? model.music.audio.levels : nil)
                .frame(width: 15, height: h * 0.4)
                .frame(width: island.sideWidth)
        }
        .frame(height: h)
    }
}

// MARK: - ホバーで開いたとき

private struct ExpandedContent: View {
    let island: IslandState
    private var model: IslandModel { island.model }

    var body: some View {
        VStack(spacing: 0) {
            // カメラ部分は避ける。右上に設定ボタン
            HStack {
                Spacer()
                Button { SettingsWindow.shared.show(model: model) } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.4))
                        .frame(width: 28, height: island.notch.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("設定（表示する欄・カレンダー）")
                .padding(.trailing, 10)
            }
            .frame(height: island.notch.height)

            let widgets = model.visibleWidgets
            if widgets.isEmpty {
                Spacer()
                Text("設定から表示する欄を選んでください")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
            } else {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(widgets.enumerated()), id: \.element) { index, widget in
                        if index > 0 { divider }
                        pane(widget)
                            .frame(width: model.width(widget))
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func pane(_ widget: NotchWidget) -> some View {
        switch widget {
        case .music: MusicPane(model: model)
        case .calendar: CalendarPane(calendar: model.calendar)
        case .files: ShelfPane(shelf: model.shelf, isDropTargeted: island.dropTargeted)
        case .memo: MemoPane(store: model.notes)
        case .pomodoro: PomodoroPane(timer: model.pomodoro)
        case .clipboard: ClipboardPane(history: model.clipboard)
        }
    }
}

private var divider: some View {
    Rectangle()
        .fill(.white.opacity(0.1))
        .frame(width: 1)
        .padding(.vertical, 12)
}

// MARK: - 文字の大きさ（全体で揃える）

enum Typo {
    static let header = Font.system(size: 11, weight: .semibold)
    static let primary = Font.system(size: 13, weight: .semibold)
    static let secondary = Font.system(size: 11)
    static let caption = Font.system(size: 9.5, weight: .medium).monospacedDigit()

    static let headerColor = Color.white.opacity(0.55)
    static let secondaryColor = Color.white.opacity(0.55)
    static let captionColor = Color.white.opacity(0.4)
}

// MARK: - 音楽欄

private struct MusicPane: View {
    let model: IslandModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            // アートワークの色でうっすら染める
            if let c = model.music.artworkColor {
                AmbientGlow(base: c, accent: model.music.accentColor, palette: model.music.palette,
                            playing: model.music.track?.isPlaying ?? false,
                            levels: model.music.audio.available ? model.music.audio.levels : nil,
                            beat: model.music.audio.available ? CGFloat(model.music.audio.beat) : 0)
                    .padding(.top, -60) // カメラの段まで自然につなげる
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if let track = model.music.track {
                VStack(spacing: 9) {
                    HStack(spacing: 12) {
                        Button { model.music.openPlayerApp() } label: {
                            Artwork(image: model.music.artwork, size: 48, corner: 10)
                                .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                        }
                        .buttonStyle(.plain)
                        .help("\(track.source == .spotify ? "Spotify" : "ミュージック") を開く")

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(Typo.primary)
                                .foregroundStyle(.white)
                            Text(track.artist)
                                .font(Typo.secondary)
                                .foregroundStyle(Typo.secondaryColor)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                        Equalizer(playing: track.isPlaying, tint: model.music.accentColor,
                      levels: model.music.audio.available ? model.music.audio.levels : nil)
                            .frame(width: 15, height: 14)
                    }

                    ProgressRow(track: track) { model.music.seek(to: $0) }

                    HStack(spacing: 30) {
                        ControlButton(symbol: "backward.fill", size: 13) { model.music.previous() }
                        ControlButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: 19) { model.music.playPause() }
                        ControlButton(symbol: "forward.fill", size: 13) { model.music.next() }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            } else {
                VStack(spacing: 12) {
                    Text("再生中の曲はありません")
                        .font(Typo.secondary)
                        .foregroundStyle(Typo.secondaryColor)
                    // 音楽アプリを開くショートカット
                    HStack(spacing: 18) {
                        ForEach(model.music.installedPlayers, id: \.self) { player in
                            PlayerShortcut(player: player) { model.music.open(player) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: model.music.artworkColor)
    }
}

/// 音楽アプリのアイコン。押すとそのアプリを開く
private struct PlayerShortcut: View {
    let player: MusicMonitor.Player
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                AppIconView(player: player)
                    .frame(width: 40, height: 40)
                    .scaleEffect(hover ? 1.08 : 1)
                Text(player.displayName)
                    .font(Typo.caption)
                    .foregroundStyle(hover ? Color.white.opacity(0.8) : Typo.captionColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
        .help("\(player.displayName) を開く")
    }
}

/// ジャケットの色で背景を染める光。再生中はゆっくり漂い、曲に合わせて動く
/// 低音：光が大きく脈打つ／中音：光の位置が揺れる／高音：色味がきらめく
private struct AmbientGlow: View {
    let base: NSColor
    let accent: NSColor?
    /// ジャケットの主な色（最大4色）
    let palette: [NSColor]
    let playing: Bool
    /// 帯域ごとの強さ（低音が先頭、0〜1）。読み取れないときは nil
    let levels: [Float]?
    /// 拍の強さ（拍の瞬間 1、すぐ減る）
    let beat: CGFloat

    private func level(_ i: Int) -> CGFloat {
        guard let levels, i < levels.count else { return 0 }
        return CGFloat(levels[i])
    }

    /// 色相をずらし、明るさを持ち上げた色
    private func shifted(_ c: NSColor, hue dh: CGFloat, bright db: CGFloat) -> Color {
        guard let rgb = c.usingColorSpace(.sRGB) else { return Color(nsColor: c) }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
        rgb.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        h = (h + dh).truncatingRemainder(dividingBy: 1); if h < 0 { h += 1 }
        // 暗い・くすんだジャケットでも光が見えるよう、鮮やかさと明るさを底上げする
        return Color(hue: h, saturation: max(s, 0.55), brightness: min(1, max(b, 0.55) + db))
    }

    var body: some View {
        if #available(macOS 15.0, *) {
            mesh
        } else {
            glow
        }
    }

    /// メッシュの9点の色。左上ほど鮮やかに、右下ほど暗く（文字が読めるように）
    private func meshColors(t: Double, high: CGFloat) -> [Color] {
        let cols = palette.isEmpty ? [accent ?? base, base] : palette
        func c(_ i: Int, _ dim: Double = 1) -> Color {
            shifted(cols[i % cols.count], hue: i == 3 ? 0.06 * high * sin(t * 3) : 0, bright: 0).opacity(dim)
        }
        return [
            c(0), c(1), c(2, 0.55),
            c(2), c(3), c(0, 0.35),
            c(1, 0.5), c(3, 0.3), .black,
        ]
    }

    /// ジャケットの色の面が、音に合わせてうねるグラデーション
    @available(macOS 15.0, *)
    private var mesh: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { context in
            let t = playing ? context.date.timeIntervalSinceReferenceDate : 0
            let bass = level(0)
            let mid = (level(1) + level(2)) / 2
            let high = level(3)
            // 曲全体の盛り上がり（低音を重めに）
            let energy = min(1, 0.55 * bass + 0.25 * mid + 0.2 * high + 0.15)
            // 中の点と辺の点を、ゆっくり＋音に合わせて動かす（角は固定）
            let cx = 0.45 + 0.12 * sin(t * 0.4) + 0.03 * mid * sin(t * 2.0)
            let cy = 0.45 + 0.12 * cos(t * 0.35) + 0.03 * mid * cos(t * 1.8)
            let top = 0.5 + 0.15 * sin(t * 0.3) + 0.03 * bass
            let left = 0.5 + 0.15 * cos(t * 0.33) - 0.03 * bass
            let right = 0.5 + 0.2 * sin(t * 0.33)
            let bottom = 0.5 + 0.2 * cos(t * 0.29)
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [Float(top), 0], [1, 0],
                    [0, Float(left)], [Float(cx), Float(cy)], [1, Float(right)],
                    [0, 1], [Float(bottom), 1], [1, 1],
                ],
                colors: meshColors(t: t, high: high),
                smoothsColors: true
            )
            .opacity(0.6 + 0.04 * Double(bass))
            .scaleEffect(1 + 0.008 * beat, anchor: UnitPoint(x: 0.17, y: 0.38)) // 拍で色の面ごとわずかにふくらむ
            .brightness(0.02 * Double(beat))           // 拍でほんのり明るく
            .saturation(1 + 0.04 * Double(bass))        // 低音でわずかに色が濃く
            // 色のついた範囲：ジャケットのあたりから、音が大きいほど広がり、静かになると縮む
            .mask(
                RadialGradient(
                    stops: [.init(color: .white, location: 0),
                            .init(color: .white, location: 0.45),
                            .init(color: .clear, location: 1)],
                    center: UnitPoint(x: 0.17, y: 0.38),
                    startRadius: 0,
                    // 拍でドクンと広がり、すっと縮む（鼓動）。曲の盛り上がりで普段の大きさも変わる
                    endRadius: playing ? 180 + 25 * energy + 25 * beat : 200
                )
            )
        }
        .mask(
            LinearGradient(stops: [.init(color: .white, location: 0),
                                   .init(color: .white, location: 0.55),
                                   .init(color: .clear, location: 0.98)],
                           startPoint: .leading, endPoint: .trailing)
        )
        .mask(
            LinearGradient(stops: [.init(color: .white, location: 0),
                                   .init(color: .white, location: 0.7),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        )
        .animation(.easeInOut(duration: 0.6), value: palette.count)
    }

    /// macOS 14 用：丸い光を重ねる
    private var glow: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { context in
            let t = playing ? context.date.timeIntervalSinceReferenceDate : 0
            let bass = level(0)
            let mid = (level(1) + level(2)) / 2
            let high = level(3)
            // 主役の色はジャケットでいちばん鮮やかな色（なければ全体の色）
            let main = accent ?? base
            ZStack {
                // 土台：ジャケット全体の色。左上をゆっくり回り、低音で脈打つ
                RadialGradient(
                    colors: [shifted(base, hue: 0, bright: 0.3 + 0.3 * bass).opacity(0.25 + 0.35 * bass), .clear],
                    center: UnitPoint(x: 0.16 + 0.10 * sin(t * 0.45) + 0.12 * mid * sin(t * 3.1),
                                      y: 0.30 + 0.10 * cos(t * 0.37) + 0.12 * mid * cos(t * 2.7)),
                    startRadius: 0,
                    endRadius: 150 + 20 * sin(t * 0.6) + 120 * bass
                )
                // 鮮やかな色：低音で大きくふくらむ
                RadialGradient(
                    colors: [shifted(main, hue: 0, bright: 0.35 * bass).opacity(0.15 + 0.75 * bass), .clear],
                    center: UnitPoint(x: 0.2 + 0.06 * sin(t * 0.7), y: 0.35 + 0.06 * cos(t * 0.6)),
                    startRadius: 0,
                    endRadius: 80 + 200 * bass
                )
                .blendMode(.plusLighter)
                // 拍：ジャケットのあたりから光がパッと広がって消える
                RadialGradient(
                    colors: [shifted(main, hue: 0, bright: 0.5).opacity(1.0 * beat),
                             shifted(main, hue: 0, bright: 0.3).opacity(0.5 * beat), .clear],
                    center: UnitPoint(x: 0.17, y: 0.38),
                    startRadius: 0,
                    endRadius: 60 + 260 * (1 - beat) * beat + 140 * beat
                )
                .blendMode(.plusLighter)
                // 中音・高音：反対側をゆっくり漂い、高音で色味がきらめく
                RadialGradient(
                    colors: [shifted(main, hue: 0.10 * high * sin(t * 4), bright: 0.35 * high)
                                .opacity(0.08 + 0.5 * max(mid, high)), .clear],
                    center: UnitPoint(x: 0.5 + 0.12 * cos(t * 0.31) + 0.15 * mid * sin(t * 2.3),
                                      y: 0.6 + 0.12 * sin(t * 0.43) + 0.15 * mid * cos(t * 1.9)),
                    startRadius: 0,
                    endRadius: 90 + 15 * cos(t * 0.5) + 120 * mid
                )
                .blendMode(.screen)
            }
        }
        // 隣の欄との境目で光がくっきり切れないよう、右端と下端に向けて消していく
        .mask(
            LinearGradient(stops: [.init(color: .white, location: 0),
                                   .init(color: .white, location: 0.45),
                                   .init(color: .clear, location: 0.97)],
                           startPoint: .leading, endPoint: .trailing)
        )
        .mask(
            LinearGradient(stops: [.init(color: .white, location: 0),
                                   .init(color: .white, location: 0.6),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        )
        .animation(.easeInOut(duration: 0.6), value: base)
    }
}

/// アプリのアイコン（macOS が持っている本物のアイコンをそのまま使う）
private struct AppIconView: View {
    let player: MusicMonitor.Player

    var body: some View {
        if let url = player.appURL {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        }
    }
}

/// 再生位置のバーと経過・残り時間。バーをクリック／ドラッグすると再生位置を動かせる
private struct ProgressRow: View {
    let track: Track
    let onSeek: (Double) -> Void

    /// ドラッグ中の位置（0〜1）。指を離すまでは表示だけ動かす
    @State private var dragRatio: Double?
    @State private var hover = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let pos = dragRatio.map { $0 * track.duration } ?? track.currentPosition(at: context.date)
            let ratio = track.duration > 0 ? pos / track.duration : 0
            let active = hover || dragRatio != nil
            HStack(spacing: 8) {
                Text(Self.format(pos))
                    .frame(width: 30, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.15))
                        Capsule().fill(.white.opacity(active ? 1 : 0.85))
                            .frame(width: max(3, geo.size.width * ratio))
                    }
                    .frame(height: active ? 6 : 3)
                    .frame(maxHeight: .infinity) // 当たり判定は行の高さ全体
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("seekBar"))
                            .onChanged { v in
                                dragRatio = min(max(v.location.x / geo.size.width, 0), 1)
                            }
                            .onEnded { v in
                                let r = min(max(v.location.x / geo.size.width, 0), 1)
                                onSeek(r * track.duration)
                                dragRatio = nil
                            }
                    )
                    .onHover { hover = $0 }
                    .animation(.easeOut(duration: 0.15), value: active)
                }
                .coordinateSpace(name: "seekBar") // バーの左端を 0 として位置を測る
                .frame(height: 14)
                Text("-" + Self.format(max(track.duration - pos, 0)))
                    .frame(width: 34, alignment: .trailing)
            }
            .font(Typo.caption)
            .foregroundStyle(active ? Color.white.opacity(0.7) : Typo.captionColor)
            .opacity(track.duration > 0 ? 1 : 0)
            .allowsHitTesting(track.duration > 0)
        }
    }

    static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - カレンダー欄

private struct CalendarPane: View {
    let calendar: CalendarMonitor
    private let cal = Calendar.current
    /// 帯に見えている週（日曜日）
    @State private var visibleWeek: Date?
    private static let stripWidth = DayCell.width * 7 + DayCell.spacing * 6

    /// 見えている7日の月（またがるときは「12月 – 1月」、今年以外は年も付ける）
    private var monthLabel: String {
        let first = visibleWeek ?? CalendarMonitor.weekStart(of: calendar.selectedDay)
        let last = cal.date(byAdding: .day, value: 6, to: first) ?? first
        let thisYear = cal.component(.year, from: Date())
        func label(_ d: Date, forceYear: Bool = false) -> String {
            let c = cal.dateComponents([.year, .month], from: d)
            return (c.year != thisYear || forceYear) ? "\(c.year ?? 0)年\(c.month ?? 0)月" : "\(c.month ?? 0)月"
        }
        if cal.isDate(first, equalTo: last, toGranularity: .month) { return label(first) }
        let crossesYear = !cal.isDate(first, equalTo: last, toGranularity: .year)
        return "\(label(first, forceYear: crossesYear)) – \(label(last, forceYear: crossesYear))"
    }

    private var isTodayVisible: Bool {
        guard let visibleWeek else { return true }
        return visibleWeek == CalendarMonitor.weekStart(of: Date())
    }

    /// 見えている週から n 週ずらした週（帯にある範囲だけ）
    private func shifted(_ n: Int) -> Date? {
        let current = visibleWeek ?? CalendarMonitor.weekStart(of: calendar.selectedDay)
        guard let target = cal.date(byAdding: .day, value: 7 * n, to: current) else { return nil }
        return calendar.weeks.first { cal.isDate($0, inSameDayAs: target) }
    }

    private func canShift(_ n: Int) -> Bool { shifted(n) != nil }

    private func shiftWeek(_ n: Int) {
        guard let week = shifted(n) else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { visibleWeek = week }
    }

    private func jump(to day: Date) {
        calendar.selectedDay = day
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            visibleWeek = CalendarMonitor.weekStart(of: day)
        }
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // 月 + 「今日」 + 設定ボタン
            HStack(spacing: 8) {
                Text(monthLabel)
                    .font(Typo.header)
                    .foregroundStyle(Typo.headerColor)
                Spacer()
                if !cal.isDateInToday(calendar.selectedDay) || !isTodayVisible {
                    Button("今日") { jump(to: cal.startOfDay(for: Date())) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                // 前の週・次の週へ（マウスでも切り替えられるように）
                HStack(spacing: 0) {
                    PageButton(symbol: "chevron.left", help: "前の週", enabled: canShift(-1)) { shiftWeek(-1) }
                    PageButton(symbol: "chevron.right", help: "次の週", enabled: canShift(1)) { shiftWeek(1) }
                }
                .padding(.horizontal, 2)
                .frame(height: 14)
                .background(Capsule().fill(.white.opacity(0.07)).padding(.vertical, -2))
            }

            // 日付の帯（日曜始まり。横スクロールで1週ずつ切り替わる）
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(calendar.weeks, id: \.self) { week in
                        HStack(spacing: DayCell.spacing) {
                            ForEach(calendar.days(inWeek: week), id: \.self) { day in
                                DayCell(day: day,
                                        isToday: cal.isDateInToday(day),
                                        isSelected: cal.isDate(day, inSameDayAs: calendar.selectedDay)) {
                                    calendar.selectedDay = day
                                }
                            }
                        }
                        .frame(width: Self.stripWidth)
                        .id(week)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $visibleWeek)
            .frame(width: Self.stripWidth, height: 36)
            .frame(maxWidth: .infinity)
            .onAppear {
                visibleWeek = CalendarMonitor.weekStart(of: calendar.selectedDay)
            }

            // 予定
            if !calendar.events.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(calendar.events) { EventRow(item: $0) }
                    }
                }
            } else if calendar.access == .unknown {
                Text("読み込み中…")
                    .font(Typo.secondary)
                    .foregroundStyle(Typo.secondaryColor)
            } else if calendar.access == .denied {
                Button { calendar.openPrivacySettings() } label: {
                    Label("カレンダーへのアクセスを許可してください", systemImage: "lock")
                        .font(Typo.secondary)
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            } else {
                Text("予定はありません")
                    .font(Typo.secondary)
                    .foregroundStyle(Typo.secondaryColor)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { calendar.openCalendarApp() }
    }
}

private struct DayCell: View {
    static let width: CGFloat = 34
    static let spacing: CGFloat = 3
    let day: Date
    let isToday: Bool
    let isSelected: Bool
    let action: () -> Void

    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "E"
        return f
    }()

    /// 日曜は赤、土曜は青、平日は白
    private var dayColor: Color {
        switch Calendar.current.component(.weekday, from: day) {
        case 1: Color(red: 1.0, green: 0.42, blue: 0.40)
        case 7: Color(red: 0.42, green: 0.66, blue: 1.0)
        default: .white
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(Self.weekday.string(from: day))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(dayColor.opacity(0.55))
                Text("\(Calendar.current.component(.day, from: day))")
                    .font(.system(size: 13, weight: isToday ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(dayColor)
                // 今日の印
                Circle()
                    .fill(.white.opacity(isToday ? 0.9 : 0))
                    .frame(width: 3, height: 3)
            }
            .frame(width: Self.width, height: 36)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.white.opacity(isSelected ? 0.16 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct EventRow: View {
    let item: CalendarItem

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "H:mm"
        return f
    }()

    var body: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(Color(nsColor: item.color))
                .frame(width: 3, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(item.isAllDay ? "終日" : "\(Self.time.string(from: item.start)) – \(Self.time.string(from: item.end))")
                    .font(Typo.caption)
                    .foregroundStyle(Typo.captionColor)
            }
        }
    }
}

// MARK: - 部品

private struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    let corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.white.opacity(0.12)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.45))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

private struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .foregroundStyle(.white.opacity(hover ? 1 : 0.85))
                .frame(width: 40, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// 再生中を示すバー。細い棒が下揃えでなめらかに弾む。止まると低く揃って静止する
private struct Equalizer: View {
    let playing: Bool
    var tint: NSColor? = nil
    /// 実際の音の強さ（読み取れないときは nil → 見た目だけの動き）
    var levels: [Float]? = nil

    /// 棒ごとに周期をずらした波を重ねて、規則的に見えない動きにする
    private static let waves: [(Double, Double, Double)] = [
        (1.7, 2.9, 0.0), (2.3, 1.3, 1.1), (1.1, 3.7, 2.3), (2.9, 1.9, 0.7),
    ]

    private var color: Color {
        // ジャケットでいちばん目立つ色（なければ白）
        guard let c = tint else { return .white }
        return Color(nsColor: c)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing || levels != nil)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let count = Self.waves.count
                let barWidth = max(2, geo.size.width / CGFloat(count * 2 - 1))
                HStack(alignment: .bottom, spacing: barWidth) {
                    ForEach(0..<count, id: \.self) { i in
                        let (f1, f2, phase) = Self.waves[i]
                        let wave = (sin(t * f1 * 2 + phase) + sin(t * f2 * 2 + phase * 1.7)) / 2 // -1〜1
                        let fake = 0.28 + 0.72 * (wave + 1) / 2
                        let level: Double = !playing ? 0.22
                            : levels.map { i < $0.count ? 0.3 + 0.5 * Double($0[i]) : fake } ?? fake
                        RoundedRectangle(cornerRadius: barWidth / 2, style: .continuous)
                            .fill(color)
                            .frame(width: barWidth, height: max(barWidth, geo.size.height * level))
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                .animation(.easeOut(duration: 0.14), value: levels) // 高さの変化をなめらかに
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: playing)
            }
        }
    }
}
