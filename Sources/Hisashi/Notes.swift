import SwiftUI
import AppKit
import Observation

/// チェックリストの1項目
struct CheckItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text = ""
    var done = false
}

/// 付箋1枚
struct Note: Identifiable, Codable, Equatable {
    var id = UUID()
    var text = ""
    var color = 0
    /// いちばん前に固定する
    var pinned = false
    /// チェックリストとして使う
    var checklist = false
    var items: [CheckItem] = []

    init(color: Int = 0) { self.color = color }

    // 前の版で保存した付箋（pinned などが無い）も読めるようにする
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        color = try c.decodeIfPresent(Int.self, forKey: .color) ?? 0
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        checklist = try c.decodeIfPresent(Bool.self, forKey: .checklist) ?? false
        items = try c.decodeIfPresent([CheckItem].self, forKey: .items) ?? []
    }

    /// 書き出し用の文字
    var plainText: String {
        checklist ? items.map { ($0.done ? "- [x] " : "- [ ] ") + $0.text }.joined(separator: "\n") : text
    }

    /// 書き出すときの名前（1行目から）
    var title: String {
        let first = (checklist ? items.first?.text : text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init)) ?? ""
        let t = first.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "メモ" : String(t.prefix(30))
    }
}

/// 付箋の色（黒いノッチの上で読みやすい淡い色）
enum NoteColor {
    static let all: [Color] = [
        Color(red: 1.00, green: 0.93, blue: 0.55), // 黄
        Color(red: 1.00, green: 0.78, blue: 0.80), // ピンク
        Color(red: 0.75, green: 0.89, blue: 1.00), // 水色
        Color(red: 0.78, green: 0.95, blue: 0.76), // 緑
        Color(red: 0.88, green: 0.82, blue: 1.00), // 紫
    ]
    static let names = ["黄", "ピンク", "水色", "緑", "紫"]

    static func color(_ i: Int) -> Color { all[((i % all.count) + all.count) % all.count] }
}

/// 付箋の一覧。中身は UserDefaults に保存する。
/// ピン留めした付箋は、いつも並びの前のほうにまとめておく
@Observable
final class NoteStore {
    private(set) var notes: [Note] = []
    /// 付箋の文字を編集中（編集中はノッチを閉じない）
    var isEditing = false
    /// この番号の付箋を真ん中へ出してほしい（並び替え・ピン留めのあと）
    var showRequest: (id: UUID, serial: Int)?
    private var serial = 0

    private let key = "notes"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([Note].self, from: data) {
            notes = saved
            normalize()
        }
    }

    func index(of id: UUID) -> Int? { notes.firstIndex { $0.id == id } }

    /// 新しい付箋を足す（色は前の付箋の次の色）
    @discardableResult
    func add() -> Note {
        let note = Note(color: (notes.last?.color ?? -1) + 1)
        notes.append(note)
        save()
        return note
    }

    func update(_ id: UUID, text: String) {
        guard let i = index(of: id), notes[i].text != text else { return }
        notes[i].text = text
        save()
    }

    func setColor(_ id: UUID, _ color: Int) {
        guard let i = index(of: id) else { return }
        notes[i].color = color
        save()
    }

    func remove(_ id: UUID) {
        notes.removeAll { $0.id == id }
        save()
    }

    // MARK: ピン留め・並び替え

    func togglePin(_ id: UUID) {
        guard let i = index(of: id) else { return }
        var note = notes.remove(at: i)
        note.pinned.toggle()
        // ピン留め：ピンの列の最後へ。外す：ピンの列のすぐ後ろへ
        let end = notes.firstIndex { !$0.pinned } ?? notes.count
        notes.insert(note, at: end)
        save()
        requestShow(id)
    }

    /// 左（-1）／右（+1）へ1つ動かす。ピン留めの列と、それ以外の列はまたがない
    func move(_ id: UUID, by offset: Int) {
        guard let i = index(of: id) else { return }
        let j = i + offset
        guard notes.indices.contains(j), notes[j].pinned == notes[i].pinned else { return }
        notes.swapAt(i, j)
        save()
        requestShow(id)
    }

    func canMove(_ id: UUID, by offset: Int) -> Bool {
        guard let i = index(of: id) else { return false }
        let j = i + offset
        return notes.indices.contains(j) && notes[j].pinned == notes[i].pinned
    }

    /// ドラッグした付箋を、落とした付箋の位置へ
    func move(_ id: UUID, onto target: UUID) {
        guard id != target, let from = index(of: id), let to = index(of: target),
              notes[from].pinned == notes[to].pinned else { return }
        let note = notes.remove(at: from)
        notes.insert(note, at: to)
        save()
        requestShow(id)
    }

    private func requestShow(_ id: UUID) {
        serial += 1
        showRequest = (id, serial)
    }

    // MARK: チェックリスト

    /// 普通のメモ ⇄ チェックリスト（中身は行ごとに引き継ぐ）
    func toggleChecklist(_ id: UUID) {
        guard let i = index(of: id) else { return }
        if notes[i].checklist {
            notes[i].text = notes[i].items.map(\.text).joined(separator: "\n")
            notes[i].checklist = false
        } else {
            let lines = notes[i].text.split(separator: "\n", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            notes[i].items = lines.isEmpty ? [CheckItem()] : lines.map { CheckItem(text: $0) }
            notes[i].checklist = true
        }
        save()
    }

    func updateItem(_ id: UUID, _ item: UUID, text: String) {
        guard let i = index(of: id), let k = notes[i].items.firstIndex(where: { $0.id == item }),
              notes[i].items[k].text != text else { return }
        notes[i].items[k].text = text
        save()
    }

    func toggleItem(_ id: UUID, _ item: UUID) {
        guard let i = index(of: id), let k = notes[i].items.firstIndex(where: { $0.id == item }) else { return }
        notes[i].items[k].done.toggle()
        save()
    }

    /// 項目のすぐ後ろ（nil なら最後）に新しい項目を足す
    @discardableResult
    func insertItem(_ id: UUID, after item: UUID?) -> UUID? {
        guard let i = index(of: id) else { return nil }
        let new = CheckItem()
        if let item, let k = notes[i].items.firstIndex(where: { $0.id == item }) {
            notes[i].items.insert(new, at: k + 1)
        } else {
            notes[i].items.append(new)
        }
        save()
        return new.id
    }

    func removeItem(_ id: UUID, _ item: UUID) {
        guard let i = index(of: id) else { return }
        notes[i].items.removeAll { $0.id == item }
        save()
    }

    func clearDone(_ id: UUID) {
        guard let i = index(of: id) else { return }
        notes[i].items.removeAll(where: \.done)
        if notes[i].items.isEmpty { notes[i].items = [CheckItem()] }
        save()
    }

    // MARK: 書き出し

    /// テキストファイルとして保存する
    func exportToFile(_ id: UUID) {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = note.title + ".txt"
        panel.allowedContentTypes = [.plainText]
        panel.level = .statusBar + 2 // ノッチより手前に出す
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? note.plainText.write(to: url, atomically: true, encoding: .utf8)
    }

    /// macOS の「メモ」アプリに新しいメモとして送る
    func sendToNotesApp(_ id: UUID) {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        // メモアプリの本文は HTML なので、記号を置き換えて1行ずつ div にする
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        let lines = note.checklist
            ? note.items.map { ($0.done ? "☑︎ " : "☐ ") + $0.text }
            : note.text.components(separatedBy: "\n")
        let html = lines.map { "<div>\(esc($0).isEmpty ? "<br>" : esc($0))</div>" }.joined()
        let body = html.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Notes\"\nactivate\nmake new note with properties {body:\"\(body)\"}\nend tell"
        DispatchQueue.global().async {
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
        }
    }

    /// ピン留めした付箋を前にまとめる
    private func normalize() {
        let pinned = notes.filter(\.pinned)
        let rest = notes.filter { !$0.pinned }
        if notes.map(\.id) != (pinned + rest).map(\.id) { notes = pinned + rest; save() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(notes) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// メモ欄：付箋を横に並べ、ノッチの中で書ける
struct MemoPane: View {
    let store: NoteStore
    @FocusState private var focused: UUID?
    /// 真ん中にある付箋の番号
    @State private var index = 0

    private func go(_ i: Int) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            index = min(max(0, i), max(0, store.notes.count - 1))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("メモ")
                    .font(Typo.header)
                    .foregroundStyle(Typo.headerColor)
                Spacer()
                if store.notes.count > 1 {
                    // 前・次の付箋へ（マウスでも切り替えられるように）
                    HStack(spacing: 2) {
                        PageButton(symbol: "chevron.left", help: "前の付箋", enabled: index > 0) { go(index - 1) }
                        Text("\(min(index, store.notes.count - 1) + 1) / \(store.notes.count)")
                            .font(Typo.caption.monospacedDigit())
                            .foregroundStyle(Typo.captionColor)
                            .frame(minWidth: 30)
                        PageButton(symbol: "chevron.right", help: "次の付箋", enabled: index < store.notes.count - 1) { go(index + 1) }
                    }
                    .padding(.horizontal, 2)
                    .frame(height: 14)
                    .background(Capsule().fill(.white.opacity(0.07)).padding(.vertical, -2))
                }
                Button {
                    let note = store.add()
                    DispatchQueue.main.async { focused = note.id }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 20, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("付箋を追加")
            }

            if store.notes.isEmpty {
                Button {
                    let note = store.add()
                    DispatchQueue.main.async { focused = note.id }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "note.text.badge.plus")
                            .font(.system(size: 18))
                        Text("付箋を追加")
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                NotePager(store: store, index: $index, focused: $focused)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .onChange(of: focused) { _, value in store.isEditing = value != nil }
        .onChange(of: store.notes.count) { old, new in
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                index = new > old ? new - 1 : min(index, max(0, new - 1))
            }
        }
        // 並び替え・ピン留めで動いた付箋を、真ん中へ
        .onChange(of: store.showRequest?.serial) { _, _ in
            guard let id = store.showRequest?.id, let i = store.index(of: id) else { return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { index = i }
        }
    }
}

/// 見出しの「‹ ›」ボタン（メモ・カレンダーで使う）
struct PageButton: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(enabled ? (hover ? 0.95 : 0.65) : 0.2))
                .frame(width: 20, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .onHover { hover = $0 }
    }
}

/// 付箋を1枚ずつ真ん中に並べ、横スワイプで隣へ切り替える
/// （離したら必ず隣の付箋が真ん中に止まる。途中で止まらない）
private struct NotePager: View {
    let store: NoteStore
    @Binding var index: Int
    var focused: FocusState<UUID?>.Binding
    /// スワイプ中に指についてくる量
    @State private var drag: CGFloat = 0
    @State private var frame: CGRect = .zero
    @State private var monitor: Any?
    @State private var axis: Axis?

    private let spacing: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            // 両隣の付箋が少しのぞく幅にする
            let cardW = store.notes.count > 1 ? max(90, w - 30) : w
            let base = (w - cardW) / 2 - CGFloat(index) * (cardW + spacing)
            HStack(spacing: spacing) {
                ForEach(Array(store.notes.enumerated()), id: \.element.id) { i, note in
                    NoteCard(note: note, store: store, focused: focused, width: cardW)
                        .opacity(i == index ? 1 : 0.55)
                        .scaleEffect(i == index ? 1 : 0.94)
                        .onTapGesture { if i != index { move(to: i) } }
                        .allowsHitTesting(true)
                }
            }
            .offset(x: base + rubber(drag))
            .frame(width: w, alignment: .leading)
            .onAppear { frame = geo.frame(in: .global) }
            .onChange(of: geo.frame(in: .global)) { _, f in frame = f }
        }
        .clipped()
        .onAppear(perform: install)
        .onDisappear(perform: uninstall)
    }

    /// 端では引っぱっても少ししか動かない
    private func rubber(_ x: CGFloat) -> CGFloat {
        let atStart = index == 0 && x > 0
        let atEnd = index >= store.notes.count - 1 && x < 0
        return (atStart || atEnd) ? x * 0.3 : x
    }

    private func move(to i: Int) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            index = min(max(0, i), max(0, store.notes.count - 1))
            drag = 0
        }
    }

    private func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            handle(e) ? nil : e
        }
    }

    private func uninstall() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }

    /// 横スワイプを受け取ったら true（その場合はほかへ流さない）
    private func handle(_ e: NSEvent) -> Bool {
        guard let win = e.window, let content = win.contentView, store.notes.count > 1 else { return false }
        // SwiftUI の座標（左上が原点）に直して、付箋の上かを見る
        let p = CGPoint(x: e.locationInWindow.x, y: content.bounds.height - e.locationInWindow.y)
        let inside = frame.insetBy(dx: -6, dy: -6).contains(p)

        // 慣性スクロールは使わない（離した時点で行き先を決める）
        if !e.momentumPhase.isEmpty { return axis == .horizontal || inside && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) }

        if e.phase.contains(.began) {
            guard inside else { axis = nil; return false }
            axis = nil
            drag = 0
        }
        if e.phase.contains(.began) || e.phase.contains(.changed) {
            guard inside || axis == .horizontal else { return false }
            if axis == nil, abs(e.scrollingDeltaX) + abs(e.scrollingDeltaY) > 1 {
                axis = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? .horizontal : .vertical
            }
            guard axis == .horizontal else { return false }
            drag += e.scrollingDeltaX
            return true
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            guard axis == .horizontal else { axis = nil; return false }
            axis = nil
            // 少しでも動かしたら、その方向の隣へ
            let threshold: CGFloat = 24
            if drag < -threshold { move(to: index + 1) }
            else if drag > threshold { move(to: index - 1) }
            else { move(to: index) }
            return true
        }
        // マウスホイール（段階的なスクロール）：1目盛りで1枚
        if e.phase.isEmpty, inside, !e.hasPreciseScrollingDeltas {
            let d = abs(e.deltaX) > abs(e.deltaY) ? e.deltaX : e.deltaY
            if d < 0 { move(to: index + 1) } else if d > 0 { move(to: index - 1) }
            return d != 0
        }
        return false
    }
}

/// 付箋1枚。クリックして書く。上の帯：ピン・チェックリスト切り替え・×。
/// 右クリック：色・並び替え・書き出し。上の帯をつかんでほかの付箋へドラッグすると並びが入れ替わる
struct NoteCard: View {
    let note: Note
    let store: NoteStore
    var focused: FocusState<UUID?>.Binding
    var width: CGFloat = 118
    @State private var hover = false
    @State private var dropTarget = false

    /// 付箋の中身を保存先と直接つなぐ（コピーを持たないので、ずれて消えることがない）
    private var text: Binding<String> {
        Binding(
            get: { store.notes.first { $0.id == note.id }?.text ?? "" },
            set: { store.update(note.id, text: $0) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if note.checklist {
                ChecklistBody(note: note, store: store, focused: focused)
            } else {
                TextEditor(text: text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.black.opacity(0.82))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused(focused, equals: note.id)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 6)
                    .background(alignment: .topLeading) {
                        // 書き始めたら（変換中の文字があっても）案内の文字は消す
                        if text.wrappedValue.isEmpty && focused.wrappedValue != note.id {
                            Text("メモを入力")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.black.opacity(0.3))
                                .padding(.horizontal, 9)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(NoteColor.color(note.color))
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(dropTarget ? 0.9 : 0), lineWidth: 2)
        )
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .dropDestination(for: String.self) { ids, _ in
            guard let s = ids.first, let id = UUID(uuidString: s) else { return false }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { store.move(id, onto: note.id) }
            return true
        } isTargeted: { dropTarget = $0 }
        .contextMenu { menu }
    }

    /// 上の帯：つかんでドラッグ＝並び替え。ボタンは文字を書く欄の外なので、カーソルは矢印のまま
    private var topBar: some View {
        HStack(spacing: 2) {
            if note.pinned {
                BarButton(symbol: "pin.fill", help: "ピン留めを外す", active: true) { store.togglePin(note.id) }
            } else if hover {
                BarButton(symbol: "pin", help: "いちばん前にピン留め") { store.togglePin(note.id) }
            }
            if hover {
                BarButton(symbol: note.checklist ? "text.alignleft" : "checklist",
                          help: note.checklist ? "普通のメモにする" : "チェックリストにする") {
                    store.toggleChecklist(note.id)
                }
            }
            Spacer(minLength: 0)
            if hover {
                BarButton(symbol: "xmark", help: "付箋を消す") { store.remove(note.id) }
            }
        }
        .frame(height: 19)
        .padding(.horizontal, 4)
        .padding(.top, 3)
        .contentShape(Rectangle())
        .draggable(note.id.uuidString) {
            // ドラッグ中に指先に出る小さな付箋
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(NoteColor.color(note.color))
                .frame(width: 60, height: 40)
                .overlay(Text(note.title).font(.system(size: 9)).foregroundStyle(.black.opacity(0.7)).padding(4))
        }
    }

    @ViewBuilder private var menu: some View {
        Button(note.pinned ? "ピン留めを外す" : "いちばん前にピン留め") { store.togglePin(note.id) }
        Button(note.checklist ? "普通のメモにする" : "チェックリストにする") { store.toggleChecklist(note.id) }
        if note.checklist {
            Button("完了した項目を消す") { store.clearDone(note.id) }
                .disabled(!note.items.contains(where: \.done))
        }
        Divider()
        Button("左へ移動") { withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { store.move(note.id, by: -1) } }
            .disabled(!store.canMove(note.id, by: -1))
        Button("右へ移動") { withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { store.move(note.id, by: 1) } }
            .disabled(!store.canMove(note.id, by: 1))
        Divider()
        Menu("色") {
            ForEach(NoteColor.names.indices, id: \.self) { i in
                Button(NoteColor.names[i]) { store.setColor(note.id, i) }
            }
        }
        Divider()
        Button("テキストファイルに書き出す…") { store.exportToFile(note.id) }
        Button("「メモ」アプリに送る") { store.sendToNotesApp(note.id) }
        Divider()
        Button("付箋を消す", role: .destructive) { store.remove(note.id) }
    }
}

/// 付箋の上の帯の小さなボタン（乗せると指のカーソル）
private struct BarButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color.black.opacity(active ? 0.7 : 0.55))
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color.black.opacity(hover ? 0.16 : (active ? 0 : 0.07))))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { h in
            hover = h
            if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .transition(.opacity)
    }
}

/// チェックリストの中身。Return で次の項目、空のまま Return でその項目を消す
private struct ChecklistBody: View {
    let note: Note
    let store: NoteStore
    var focused: FocusState<UUID?>.Binding

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(note.items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Button { withAnimation(.easeOut(duration: 0.15)) { store.toggleItem(note.id, item.id) } } label: {
                            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.black.opacity(item.done ? 0.45 : 0.5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        TextField("項目", text: Binding(
                            get: { store.notes.first { $0.id == note.id }?.items.first { $0.id == item.id }?.text ?? "" },
                            set: { store.updateItem(note.id, item.id, text: $0) }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.black.opacity(item.done ? 0.4 : 0.82))
                        .strikethrough(item.done, color: .black.opacity(0.4))
                        .focused(focused, equals: item.id)
                        .onSubmit {
                            let current = store.notes.first { $0.id == note.id }?.items ?? []
                            let nowText = current.first { $0.id == item.id }?.text ?? ""
                            if nowText.isEmpty && current.count > 1 {
                                // 空のまま Return：この項目を消す
                                let i = note.items.firstIndex { $0.id == item.id } ?? 0
                                store.removeItem(note.id, item.id)
                                let rest = store.notes.first { $0.id == note.id }?.items ?? []
                                focused.wrappedValue = rest.isEmpty ? nil : rest[max(0, i - 1)].id
                            } else if let new = store.insertItem(note.id, after: item.id) {
                                DispatchQueue.main.async { focused.wrappedValue = new }
                            }
                        }
                    }
                }
                Button {
                    if let new = store.insertItem(note.id, after: nil) {
                        DispatchQueue.main.async { focused.wrappedValue = new }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
                        Text("項目を追加").font(.system(size: 10.5))
                    }
                    .foregroundStyle(Color.black.opacity(0.35))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            .padding(.horizontal, 9)
            .padding(.bottom, 8)
        }
    }
}
