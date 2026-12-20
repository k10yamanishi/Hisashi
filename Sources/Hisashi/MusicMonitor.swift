import AppKit
import Observation

struct Track: Equatable {
    var title: String
    var artist: String
    var isPlaying: Bool
    var source: MusicMonitor.Player
    /// 取得した時点の再生位置（秒）と曲の長さ（秒）
    var position: Double = 0
    var duration: Double = 0
    var fetchedAt = Date()

    /// 今の再生位置（取得後の経過時間を足して推定）
    func currentPosition(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        let p = isPlaying ? position + date.timeIntervalSince(fetchedAt) : position
        return min(max(p, 0), duration)
    }
}

/// ミュージック.app と Spotify の再生状況を AppleScript で定期取得する
@Observable
final class MusicMonitor {
    enum Player: String {
        case spotify = "Spotify"
        case music = "Music"

        var bundleID: String {
            switch self {
            case .spotify: "com.spotify.client"
            case .music: "com.apple.Music"
            }
        }

        var displayName: String {
            switch self {
            case .spotify: "Spotify"
            case .music: "ミュージック"
            }
        }

        /// この Mac に入っていればアプリの場所
        var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    }

    /// この Mac に入っている音楽アプリ（曲がないときのショートカット用）
    var installedPlayers: [Player] { [Player.spotify, .music].filter { $0.appURL != nil } }

    func open(_ player: Player) {
        guard let url = player.appURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private(set) var track: Track?
    private(set) var artwork: NSImage?
    /// アートワークの平均色（背景をうっすら染めるのに使う）
    private(set) var artworkColor: NSColor?
    /// ジャケットでいちばん目立つ鮮やかな色（再生中のバー用）
    private(set) var accentColor: NSColor?
    /// ジャケットの主な色（鮮やかな順に最大4色）。背景のグラデーション用
    private(set) var palette: [NSColor] = []
    /// 再生中の音の強さ（バーを音に合わせて動かす）
    let audio = AudioLevelMonitor()

    @ObservationIgnored private let queue = DispatchQueue(label: "hisashi.music")
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var artworkKey: String?

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.poll() }
    }

    // MARK: - 操作

    func playPause() { send("playpause") }

    /// 再生中のアプリ（Spotify / ミュージック）を前面に出す
    func openPlayerApp() {
        guard let player = track?.source,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
    func next() { send("next track") }

    /// 再生位置を秒で指定して移動する
    func seek(to seconds: Double) {
        guard var t = track, t.duration > 0 else { return }
        let target = min(max(seconds, 0), t.duration)
        // 次の取得を待たずに表示を先に進めて、バーが一瞬戻って見えないようにする
        t.position = target
        t.fetchedAt = Date()
        track = t
        let value = String(format: "%.2f", target)
        queue.async {
            Self.run("tell application \"\(t.source.rawValue)\" to set player position to \(value)")
        }
    }
    func previous() { send("previous track") }

    private func send(_ command: String) {
        guard let player = track?.source else { return }
        queue.async {
            Self.run("tell application \"\(player.rawValue)\" to \(command)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.poll() }
        }
    }

    // MARK: - 取得

    private func poll() {
        queue.async {
            let result = Self.fetch()
            DispatchQueue.main.async { self.apply(result) }
        }
    }

    private func apply(_ result: (Track, String?)?) {
        guard let (newTrack, artURL) = result else {
            track = nil
            artwork = nil
            artworkColor = nil
            accentColor = nil
            palette = []
            artworkKey = nil
            audio.update(playing: false, bundleID: nil)
            return
        }
        track = newTrack
        audio.update(playing: newTrack.isPlaying, bundleID: newTrack.source.bundleID)
        let key = "\(newTrack.source)|\(newTrack.title)|\(newTrack.artist)"
        guard key != artworkKey else { return }
        artworkKey = key
        artwork = nil
        artworkColor = nil
        accentColor = nil
        queue.async {
            let image = Self.loadArtwork(for: newTrack.source, url: artURL)
            let color = image.flatMap(Self.averageColor)
            let accent = image.flatMap(Self.vividColor)
            let palette = image.map(Self.palette) ?? []
            DispatchQueue.main.async {
                if self.artworkKey == key {
                    self.artwork = image
                    self.artworkColor = color
                    self.accentColor = accent
                    self.palette = palette
                }
            }
        }
    }

    /// 起動中のプレーヤーから曲情報を取る。再生中のものを優先し、なければ一時停止中のもの。
    private static func fetch() -> (Track, String?)? {
        var paused: (Track, String?)?
        for player in [Player.spotify, .music] where isRunning(player) {
            let artPart = player == .spotify ? " & linefeed & (artwork url of current track)" : ""
            let script = """
            tell application "\(player.rawValue)"
                if player state is stopped then return ""
                return (player state as text) & linefeed & (player position as text) & linefeed & (duration of current track as text) & linefeed & (name of current track) & linefeed & (artist of current track)\(artPart)
            end tell
            """
            guard let out = run(script)?.stringValue, !out.isEmpty else { continue }
            let parts = out.components(separatedBy: "\n")
            guard parts.count >= 5 else { continue }
            func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
            // Spotify は曲の長さがミリ秒、ミュージックは秒
            let duration = player == .spotify ? num(parts[2]) / 1000 : num(parts[2])
            let t = Track(title: parts[3], artist: parts[4], isPlaying: parts[0] == "playing", source: player,
                          position: num(parts[1]), duration: duration, fetchedAt: Date())
            let art = parts.count >= 6 ? parts[5] : nil
            if t.isPlaying { return (t, art) }
            paused = paused ?? (t, art)
        }
        return paused
    }

    private static func loadArtwork(for player: Player, url: String?) -> NSImage? {
        switch player {
        case .spotify:
            guard let url, let u = URL(string: url), let data = try? Data(contentsOf: u) else { return nil }
            return NSImage(data: data)
        case .music:
            let desc = run("tell application \"Music\" to get data of artwork 1 of current track")
            guard let data = desc?.data, !data.isEmpty else { return nil }
            return NSImage(data: data)
        }
    }

    /// 画像を 1×1 に縮めて平均色を出す
    private static func averageColor(_ image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                       blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }

    /// ジャケットを縮小して色相ごとに集計し、鮮やかさと面積がいちばん大きい色を返す。
    /// 白黒・灰色ばかりのジャケットでは nil（その場合は白で表示する）
    private static func vividColor(_ image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))

        let bins = 12
        var weight = [Double](repeating: 0, count: bins)
        var sumH = [Double](repeating: 0, count: bins)
        var sumS = [Double](repeating: 0, count: bins)
        var sumB = [Double](repeating: 0, count: bins)
        for i in 0..<(n * n) {
            let c = NSColor(srgbRed: CGFloat(px[i * 4]) / 255, green: CGFloat(px[i * 4 + 1]) / 255,
                            blue: CGFloat(px[i * 4 + 2]) / 255, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            c.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            guard s > 0.25, b > 0.25 else { continue } // 灰色・暗い部分は数えない
            let w = Double(s * b)
            let k = min(bins - 1, Int(h * CGFloat(bins)))
            weight[k] += w
            sumH[k] += Double(h) * w; sumS[k] += Double(s) * w; sumB[k] += Double(b) * w
        }
        guard let best = weight.indices.max(by: { weight[$0] < weight[$1] }),
              weight[best] > Double(n * n) * 0.02 else { return nil }
        let w = weight[best]
        // 黒の上で見えるよう、明るさと鮮やかさを少し持ち上げる
        return NSColor(hue: sumH[best] / w,
                       saturation: min(1, max(0.45, sumS[best] / w)),
                       brightness: max(0.85, sumB[best] / w), alpha: 1)
    }

    /// ジャケットを色相ごとに集計し、目立つ色を最大4色返す（灰色ばかりなら明るさの違う色で埋める）
    private static func palette(_ image: NSImage) -> [NSColor] {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        let bins = 18
        var weight = [Double](repeating: 0, count: bins)
        var sumR = [Double](repeating: 0, count: bins), sumG = sumR, sumB = sumR
        var grayR = 0.0, grayG = 0.0, grayB = 0.0, grayN = 0.0
        for i in 0..<(n * n) {
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let c = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
            c.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
            if s < 0.2 || v < 0.15 { grayR += r; grayG += g; grayB += b; grayN += 1; continue }
            let w = Double(s) * Double(v) + 0.05
            let k = min(bins - 1, Int(h * CGFloat(bins)))
            weight[k] += w; sumR[k] += r * w; sumG[k] += g * w; sumB[k] += b * w
        }
        var picked: [Int] = []
        for k in weight.indices.sorted(by: { weight[$0] > weight[$1] }) where weight[k] > Double(n * n) * 0.01 {
            // となりの色相ばかりにならないよう、近すぎる色は飛ばす
            if picked.contains(where: { min(abs($0 - k), bins - abs($0 - k)) < 2 }) { continue }
            picked.append(k)
            if picked.count == 4 { break }
        }
        var colors = picked.map { k in
            NSColor(srgbRed: sumR[k] / weight[k], green: sumG[k] / weight[k], blue: sumB[k] / weight[k], alpha: 1)
        }
        if colors.isEmpty, grayN > 0 {
            colors = [NSColor(srgbRed: grayR / grayN, green: grayG / grayN, blue: grayB / grayN, alpha: 1)]
        }
        return colors
    }

    /// プレーヤーを勝手に起動しないよう、起動中かを先に確認する
    private static func isRunning(_ player: Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
    }

    @discardableResult
    private static func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}
