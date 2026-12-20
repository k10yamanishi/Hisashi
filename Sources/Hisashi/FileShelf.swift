import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Observation

/// ファイルの一時置き場。ファイル自体はコピーせず、場所（URL）だけを覚えておく。
@Observable
final class FileShelf {
    private(set) var items: [URL] = []
    /// 置き場からファイルをドラッグして持ち出している最中
    var isDraggingOut = false

    private let key = "shelfItems"

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        items = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ urls: [URL]) {
        for url in urls where !items.contains(url) {
            items.append(url)
        }
        save()
    }

    func remove(_ url: URL) {
        items.removeAll { $0 == url }
        save()
    }

    /// もう存在しないファイルを一覧から外す
    func prune() {
        let before = items.count
        items.removeAll { !FileManager.default.fileExists(atPath: $0.path) }
        if items.count != before { save() }
    }

    func clear() {
        items.removeAll()
        save()
    }

    func open(_ url: URL) { NSWorkspace.shared.open(url) }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    /// AirDrop で送る（macOS の送信先選択画面が開く）
    func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    /// ドロップされたものからファイル URL を取り出して追加する
    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { [weak self] data, _ in
                guard let data = data as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                DispatchQueue.main.async { self?.add([url]) }
            }
        }
        return accepted
    }

    private func save() {
        // 消えたファイルは自動で外す
        items.removeAll { !FileManager.default.fileExists(atPath: $0.path) }
        UserDefaults.standard.set(items.map(\.path), forKey: key)
    }
}

// MARK: - 置き場の欄

struct ShelfPane: View {
    let shelf: FileShelf
    let isDropTargeted: Bool

    private let columns = [GridItem(.adaptive(minimum: 64), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("ファイル")
                    .font(Typo.header)
                    .foregroundStyle(Typo.headerColor)
                if !shelf.items.isEmpty {
                    Text("\(shelf.items.count)")
                        .font(Typo.caption)
                        .foregroundStyle(Typo.captionColor)
                }
                Spacer()
                if !shelf.items.isEmpty {
                    Button { shelf.airDrop(shelf.items) } label: {
                        AirDropGlyph()
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 13, height: 13)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("ここにあるファイルをすべて AirDrop で送る")
                    Button { shelf.clear() } label: {
                        Image(systemName: "xmark.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .help("一覧を空にする（ファイル自体は消えません）")
                }
            }

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .foregroundStyle(.white.opacity(isDropTargeted ? 0.7 : (shelf.items.isEmpty ? 0.25 : 0)))
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.white.opacity(isDropTargeted ? 0.08 : 0))
                    )

                if shelf.items.isEmpty {
                    VStack(spacing: 4) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 16))
                        Text("ファイルをドロップ")
                            .font(Typo.secondary)
                    }
                    .foregroundStyle(.white.opacity(isDropTargeted ? 0.9 : 0.45))
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(shelf.items, id: \.self) { url in
                                ShelfItem(url: url, shelf: shelf)
                            }
                        }
                        .padding(4)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }
}

private struct ShelfItem: View {
    let url: URL
    let shelf: FileShelf
    @State private var hover = false

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 32, height: 32)
            Text(url.lastPathComponent)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(width: 64, height: 52)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(hover ? 0.1 : 0))
        )
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { shelf.remove(url) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.8), .black)
                }
                .buttonStyle(.plain)
                .help("一覧から外す")
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { shelf.open(url) }
        .onDrag {
            shelf.isDraggingOut = true
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        }
        .contextMenu {
            Button("開く") { shelf.open(url) }
            Button("Finder で表示") { shelf.reveal(url) }
            Button("AirDrop で送る") { shelf.airDrop([url]) }
            Divider()
            Button("一覧から外す") { shelf.remove(url) }
        }
        .help(url.path)
    }
}

/// AirDrop の印（真ん中の点と、それを下以外から囲む弧）。ほかの記号と同じ白い線で描く
struct AirDropGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let c = CGPoint(x: size.width / 2, y: size.height * 0.56)
            let line = max(1, s * 0.1)
            // 下側の開いた弧を3本
            for r in [s * 0.2, s * 0.34, s * 0.48] {
                var p = Path()
                p.addArc(center: c, radius: r, startAngle: .degrees(130), endAngle: .degrees(50), clockwise: false)
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: line, lineCap: .round))
            }
            // 真ん中の点
            let d = s * 0.16
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)), with: .foreground)
        }
    }
}
