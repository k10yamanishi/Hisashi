import EventKit
import AppKit
import Observation

struct CalendarItem: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: NSColor
}

/// 設定画面に並べるカレンダー1つ分
struct CalendarSourceItem: Identifiable, Equatable {
    let id: String        // EKCalendar.calendarIdentifier
    let name: String
    let group: String     // アカウント名（iCloud / Google など）
    let color: NSColor
}

/// macOS のカレンダー（EventKit）から、選択中の日の予定を読む。
/// システム設定に追加した Google アカウントのカレンダーもここに含まれる。
@Observable
final class CalendarMonitor {
    enum Access { case unknown, granted, denied }

    private(set) var access: Access = .unknown
    private(set) var events: [CalendarItem] = []
    private(set) var calendars: [CalendarSourceItem] = []

    /// 表示しないカレンダーの ID（初期状態は全部表示）
    private(set) var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hiddenCalendars") ?? [])

    var selectedDay: Date = Calendar.current.startOfDay(for: Date()) {
        didSet { reload() }
    }

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var timer: Timer?

    /// 日曜始まりのカレンダー
    static var weekCalendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 1
        return c
    }

    /// その日が含まれる週の日曜日
    static func weekStart(of day: Date) -> Date {
        weekCalendar.dateInterval(of: .weekOfYear, for: day)?.start ?? Calendar.current.startOfDay(for: day)
    }

    /// 帯に並べる週（今週の8週前から26週後まで。1週ずつ横に切り替える）
    var weeks: [Date] {
        let thisWeek = Self.weekStart(of: Date())
        return (-8...26).compactMap { Self.weekCalendar.date(byAdding: .weekOfYear, value: $0, to: thisWeek) }
    }

    /// 週の7日分
    func days(inWeek start: Date) -> [Date] {
        (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
    }

    func start() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            access = .granted
            reloadAll()
        case .notDetermined:
            store.requestFullAccessToEvents { [weak self] ok, _ in
                DispatchQueue.main.async {
                    self?.access = ok ? .granted : .denied
                    self?.reloadAll()
                }
            }
        default:
            access = .denied
        }

        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in self?.reloadAll() }
        // 日付が変わったときのために定期更新
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.reload() }
    }

    // MARK: - 表示するカレンダーの選択

    func isShown(_ id: String) -> Bool { !hidden.contains(id) }

    func setShown(_ id: String, _ shown: Bool) {
        if shown { hidden.remove(id) } else { hidden.insert(id) }
        UserDefaults.standard.set(Array(hidden), forKey: "hiddenCalendars")
        reload()
    }

    // MARK: - 読み込み

    private func reloadAll() {
        loadCalendars()
        reload()
    }

    private func loadCalendars() {
        guard access == .granted else { calendars = []; return }
        calendars = store.calendars(for: .event)
            .map {
                CalendarSourceItem(id: $0.calendarIdentifier, name: $0.title,
                                   group: $0.source?.title ?? "その他", color: $0.color ?? .systemBlue)
            }
            .sorted { ($0.group, $0.name) < ($1.group, $1.name) }
    }

    private func reload() {
        guard access == .granted else { events = []; return }
        let cal = Calendar.current
        let start = cal.startOfDay(for: selectedDay)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return }
        let shown = store.calendars(for: .event).filter { isShown($0.calendarIdentifier) }
        guard !shown.isEmpty else { events = []; return }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: shown)
        events = store.events(matching: predicate)
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
            .map {
                CalendarItem(
                    id: $0.eventIdentifier ?? UUID().uuidString,
                    title: $0.title ?? "（タイトルなし）",
                    start: $0.startDate, end: $0.endDate, isAllDay: $0.isAllDay,
                    color: $0.calendar?.color ?? .systemBlue
                )
            }
    }

    func openCalendarApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}
