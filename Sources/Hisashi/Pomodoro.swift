import SwiftUI
import AppKit
import Observation

/// ポモドーロタイマー：集中 → 短い休憩 → … → 4回ごとに長い休憩。
/// 集中が終わると休憩は自動で始まり、休憩が終わったら止まって次の集中を待つ
@Observable
final class Pomodoro {
    enum Phase: String {
        case focus, shortBreak, longBreak

        var title: String {
            switch self {
            case .focus: "集中"
            case .shortBreak: "休憩"
            case .longBreak: "長い休憩"
            }
        }

        var color: Color {
            switch self {
            case .focus: Color(red: 1.0, green: 0.42, blue: 0.36)
            case .shortBreak: Color(red: 0.38, green: 0.85, blue: 0.62)
            case .longBreak: Color(red: 0.42, green: 0.7, blue: 1.0)
            }
        }
    }

    private(set) var phase: Phase = .focus
    private(set) var running = false
    /// 動いているときの終わる時刻
    private var endDate: Date?
    /// 止めているときの残り秒数
    private var pausedRemaining: TimeInterval?
    /// この周回で終えた集中の回数（長い休憩のあと 0 に戻る）
    private(set) var completedFocus = 0
    /// 今日終えた集中の回数
    private(set) var todayCount = 0
    /// 画面を更新するための「今」
    private(set) var now = Date()
    /// 切り替わった直後（閉じたノッチで知らせる）
    private(set) var justSwitched: Date?

    @ObservationIgnored private var timer: Timer?

    // 時間（分）は設定で変えられる
    var focusMinutes: Int { didSet { save() } }
    var shortMinutes: Int { didSet { save() } }
    var longMinutes: Int { didSet { save() } }
    let longEvery = 4

    init() {
        let d = UserDefaults.standard
        focusMinutes = d.object(forKey: "pomoFocus") as? Int ?? 25
        shortMinutes = d.object(forKey: "pomoShort") as? Int ?? 5
        longMinutes = d.object(forKey: "pomoLong") as? Int ?? 15
        if d.string(forKey: "pomoDay") == Self.dayKey() { todayCount = d.integer(forKey: "pomoToday") }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(focusMinutes, forKey: "pomoFocus")
        d.set(shortMinutes, forKey: "pomoShort")
        d.set(longMinutes, forKey: "pomoLong")
    }

    func duration(of p: Phase) -> TimeInterval {
        TimeInterval(60 * (p == .focus ? focusMinutes : p == .shortBreak ? shortMinutes : longMinutes))
    }

    /// 残り秒数
    var remaining: TimeInterval {
        if let endDate { return max(0, endDate.timeIntervalSince(now)) }
        return pausedRemaining ?? duration(of: phase)
    }

    /// 進んだ割合（0〜1）
    var progress: Double { 1 - remaining / max(1, duration(of: phase)) }

    /// 始めたあと（止めている間も含む）
    var isActive: Bool { running || pausedRemaining != nil }

    var timeText: String {
        let s = Int(remaining.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func start() {
        guard !running else { return }
        endDate = Date().addingTimeInterval(pausedRemaining ?? duration(of: phase))
        pausedRemaining = nil
        running = true
        now = Date()
        startTicking()
    }

    func pause() {
        guard running else { return }
        pausedRemaining = remaining
        endDate = nil
        running = false
        stopTicking()
    }

    func toggle() { running ? pause() : start() }

    /// 今の段階を最初からに戻す
    func reset() {
        running = false
        endDate = nil
        pausedRemaining = nil
        stopTicking()
    }

    /// 次の段階へ飛ばす
    func skip() { advance(countFocus: false) }

    private func startTicking() {
        stopTicking()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTicking() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        now = Date()
        if running, remaining <= 0 { advance(countFocus: true) }
    }

    private func advance(countFocus: Bool) {
        let wasFocus = phase == .focus
        if wasFocus {
            if countFocus {
                completedFocus += 1
                bumpToday()
            }
            phase = completedFocus >= longEvery ? .longBreak : .shortBreak
        } else {
            if phase == .longBreak { completedFocus = 0 }
            phase = .focus
        }
        endDate = nil
        pausedRemaining = nil
        running = false
        stopTicking()
        if countFocus {
            justSwitched = Date()
            NSSound(named: wasFocus ? "Glass" : "Hero")?.play()
        }
        // 集中が終わったら休憩は自動で始める。休憩のあとは自分で始める
        if wasFocus && countFocus { start() } else { now = Date() }
    }

    private func bumpToday() {
        let d = UserDefaults.standard
        if d.string(forKey: "pomoDay") != Self.dayKey() { todayCount = 0 }
        todayCount += 1
        d.set(Self.dayKey(), forKey: "pomoDay")
        d.set(todayCount, forKey: "pomoToday")
    }

    private static func dayKey() -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return "\(c.year!)-\(c.month!)-\(c.day!)"
    }

    /// 切り替わってから数秒は、閉じたノッチに段階の名前を出す
    var showsSwitchBanner: Bool {
        guard let justSwitched else { return false }
        return now.timeIntervalSince(justSwitched) < 4
    }
}

/// ポモドーロ欄
struct PomodoroPane: View {
    let timer: Pomodoro

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("ポモドーロ")
                    .font(Typo.header)
                    .foregroundStyle(Typo.headerColor)
                Spacer()
                if timer.todayCount > 0 {
                    Text("今日 \(timer.todayCount) 回")
                        .font(Typo.caption)
                        .foregroundStyle(Typo.captionColor)
                }
            }

            HStack(spacing: 14) {
                // 残り時間の輪
                ZStack {
                    Circle().stroke(.white.opacity(0.1), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: timer.progress)
                        .stroke(timer.phase.color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.5), value: timer.progress)
                    VStack(spacing: 1) {
                        Text(timer.timeText)
                            .font(.system(size: 19, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                        Text(timer.phase.title)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(timer.phase.color)
                    }
                }
                .frame(width: 92, height: 92)

                VStack(alignment: .leading, spacing: 10) {
                    // 周回の進み具合（4つの点）
                    HStack(spacing: 5) {
                        ForEach(0..<timer.longEvery, id: \.self) { i in
                            Circle()
                                .fill(i < timer.completedFocus ? Pomodoro.Phase.focus.color : .white.opacity(0.15))
                                .frame(width: 6, height: 6)
                        }
                    }

                    Button(action: timer.toggle) {
                        HStack(spacing: 5) {
                            Image(systemName: timer.running ? "pause.fill" : "play.fill")
                                .font(.system(size: 10))
                            Text(timer.running ? "一時停止" : (timer.isActive ? "再開" : "開始"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background(Capsule().fill(timer.phase.color))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 12) {
                        SmallIconButton(symbol: "arrow.counterclockwise", help: "この段階を最初から") { timer.reset() }
                            .disabled(!timer.isActive)
                            .opacity(timer.isActive ? 1 : 0.35)
                        SmallIconButton(symbol: "forward.end.fill", help: "次の段階へ") { timer.skip() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }
}

private struct SmallIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// 閉じたノッチ：左に小さな輪、右に残り時間（切り替わった直後は段階の名前）
struct CollapsedPomodoro: View {
    let island: IslandState
    private var model: IslandModel { island.model }

    var body: some View {
        let t = model.pomodoro
        let h = island.notch.height
        HStack(spacing: 0) {
            ZStack {
                Circle().stroke(.white.opacity(0.15), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: t.progress)
                    .stroke(t.phase.color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: h * 0.45, height: h * 0.45)
            .frame(width: island.sideWidth)
            Spacer(minLength: island.notch.width)
            Text(t.showsSwitchBanner ? t.phase.title : t.timeText)
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(t.running ? t.phase.color : .white.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: island.sideWidth)
        }
        .frame(height: h)
    }
}
