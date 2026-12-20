import Accelerate
import AppKit
import CoreAudio
import CoreMedia
import Observation
import ScreenCaptureKit

/// 再生アプリの音を ScreenCaptureKit で読み取り、低音〜高音の4つの帯域の強さ（0〜1）を出す。
/// 「画面収録とシステムオーディオ録音」の許可が必要。許可がないときは available が false のまま。
@Observable
final class AudioLevelMonitor: NSObject, SCStreamOutput, SCStreamDelegate {
    static let bandCount = 4

    /// 帯域ごとの強さ（0〜1）。低音が先頭
    private(set) var levels: [Float] = Array(repeating: 0, count: AudioLevelMonitor.bandCount)
    /// 拍（キック）の強さ。拍の瞬間に 1 になり、すぐ減っていく
    private(set) var beat: Float = 0
    /// 音を読み取れているか
    private(set) var available = false
    /// 画面収録の許可がなくて読み取れなかった
    private(set) var permissionDenied = false
    @ObservationIgnored private var askedPermission = false

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var currentBundleID: String?
    @ObservationIgnored private var starting = false
    @ObservationIgnored private let queue = DispatchQueue(label: "hisashi.audio")

    // 解析用（queue 上でのみ触る）
    @ObservationIgnored private let fftSize = 1024
    @ObservationIgnored private var ring: [Float] = []
    @ObservationIgnored private var window: [Float] = []
    @ObservationIgnored private var dft: vDSP.DiscreteFourierTransform<Float>?
    @ObservationIgnored private var smoothed = [Float](repeating: 0, count: AudioLevelMonitor.bandCount)
    @ObservationIgnored private var lastPublish = Date.distantPast
    @ObservationIgnored private var sampleRate: Double = 48_000
    /// 帯域ごとの「最近の平均的な大きさ」（dB）。これより大きい瞬間を強く見せる
    @ObservationIgnored private var meanDB = [Float](repeating: -200, count: AudioLevelMonitor.bandCount)
    /// 読み取った音が実際に耳に届くまでの遅れ（秒）。表示をこの分だけ遅らせる
    @ObservationIgnored private var outputDelay: TimeInterval = 0.05
    @ObservationIgnored private var pending: [(at: Date, levels: [Float], beat: Float)] = []
    // 拍の検出用
    @ObservationIgnored private var bassDB: Float = -200
    @ObservationIgnored private var bassDBSlow: Float = -200
    @ObservationIgnored private var prevBassDB: Float = -200
    @ObservationIgnored private var kick: Float = 0
    @ObservationIgnored private var lastKick = Date.distantPast
    @ObservationIgnored private var lastAnalyze = Date()

    override init() {
        super.init()
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: fftSize, isHalfWindow: false)
        dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: fftSize, direction: .forward,
                                                transformType: .complexComplex, ofType: Float.self)
    }

    /// 再生中ならそのアプリの音の読み取りを始め、止まっていれば止める
    func update(playing: Bool, bundleID: String?) {
        if playing, let bundleID {
            if bundleID != currentBundleID || stream == nil { start(bundleID: bundleID) }
        } else if stream != nil {
            stop()
        }
    }

    private func start(bundleID: String) {
        guard !starting else { return }
        starting = true
        stop()
        currentBundleID = bundleID
        let delay = Self.currentOutputDelay()
        queue.async { self.outputDelay = delay; self.pending.removeAll() }
        Task { @MainActor in
            defer { starting = false }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let display = content.displays.first else { return }
                // 再生アプリの音だけを拾う（見つからなければ Mac 全体の音）
                let filter: SCContentFilter
                if let app = content.applications.first(where: { $0.bundleIdentifier == bundleID }) {
                    filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
                } else {
                    filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
                }
                let config = SCStreamConfiguration()
                config.capturesAudio = true
                config.excludesCurrentProcessAudio = true
                config.sampleRate = 48_000
                config.channelCount = 1
                // 映像は使わないので最小にする
                config.width = 2
                config.height = 2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                config.queueDepth = 3

                let s = SCStream(filter: filter, configuration: config, delegate: self)
                try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
                try await s.startCapture()
                stream = s
                available = true
                permissionDenied = false
            } catch {
                // 許可がない場合は、macOS の許可の案内を1回だけ出す
                if (error as NSError).code == -3801 {
                    permissionDenied = true
                    if !askedPermission {
                        askedPermission = true
                        CGRequestScreenCaptureAccess()
                    }
                }
                // 許可がない・取得に失敗 → 見た目だけの動きに戻す
                available = false
                stream = nil
            }
        }
    }

    /// 許可をもらったあとなどに、もう一度読み取りを試す
    func retry() {
        guard let id = currentBundleID else { return }
        stream = nil
        start(bundleID: id)
    }

    /// システム設定の「画面収録とシステムオーディオ録音」を開く
    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func stop() {
        let s = stream
        stream = nil
        available = false
        levels = Array(repeating: 0, count: Self.bandCount)
        beat = 0
        Task { try? await s?.stopCapture() }
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            self.stream = nil
            self.available = false
        }
    }

    // MARK: - SCStreamOutput（queue 上で呼ばれる）

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        if let desc = sampleBuffer.formatDescription?.audioStreamBasicDescription {
            sampleRate = desc.mSampleRate
        }
        try? sampleBuffer.withAudioBufferList { list, _ in
            guard let buf = list.first, let data = buf.mData else { return }
            let count = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)
            ring.append(contentsOf: samples)
        }
        if ring.count > fftSize * 4 { ring.removeFirst(ring.count - fftSize * 4) }
        guard ring.count >= fftSize else { return }
        analyze(Array(ring.suffix(fftSize)))
    }

    private func analyze(_ frame: [Float]) {
        guard let dft else { return }
        let windowed = vDSP.multiply(frame, window)
        let zeros = [Float](repeating: 0, count: fftSize)
        let (re, im) = dft.transform(real: windowed, imaginary: zeros)
        let half = fftSize / 2
        var mags = [Float](repeating: 0, count: half)
        for i in 0..<half { mags[i] = sqrtf(re[i] * re[i] + im[i] * im[i]) }

        // 帯域（Hz）: 低音 / 中低音 / 中高音 / 高音
        let edges: [Double] = [40, 250, 1_000, 4_000, 12_000]
        let binHz = sampleRate / Double(fftSize)
        for b in 0..<Self.bandCount {
            let lo = max(1, Int(edges[b] / binHz))
            let hi = min(half, max(lo + 1, Int(edges[b + 1] / binHz)))
            let avg = vDSP.mean(Array(mags[lo..<hi]))
            let db = 20 * log10f(avg + 1e-7)
            if b == 0 { bassDB = db }
            // 最近の平均（約1.5秒）より大きい瞬間ほど高くする → 拍やアタックで跳ね、静かなところで沈む
            if meanDB[b] < -150 { meanDB[b] = db }
            meanDB[b] += (db - meanDB[b]) * 0.012
            var level = min(max((db - meanDB[b] + 4) / 13, 0), 1)
            if db < -75 { level = 0 } // ほぼ無音
            // 上がるときは速く、下がるときは少しゆっくり
            smoothed[b] += (level - smoothed[b]) * (level > smoothed[b] ? 0.75 : 0.28)
        }

        // 拍の検出：低音の大きさ（dB）が、直前の平均より急に上がった瞬間を拍とみなす
        let now = Date()
        let dt = Float(min(now.timeIntervalSince(lastAnalyze), 0.1))
        lastAnalyze = now
        if bassDBSlow < -150 { bassDBSlow = bassDB }
        let rise = bassDB - bassDBSlow
        kick *= expf(-dt / 0.2) // 約0.2秒で消える
        if rise > 3.5, bassDB > prevBassDB, bassDB > -60, now.timeIntervalSince(lastKick) > 0.24 {
            kick = min(1, 0.6 + (rise - 3.5) / 8) // 強い拍ほど大きく
            lastKick = now
        }
        prevBassDB = bassDB
        bassDBSlow += (bassDB - bassDBSlow) * 0.06

        // 耳に届く時刻に合わせて出す
        pending.append((now.addingTimeInterval(outputDelay), smoothed, kick))
        var due: (levels: [Float], beat: Float)?
        while let first = pending.first, first.at <= now {
            due = (first.levels, first.beat)
            pending.removeFirst()
        }
        guard let out = due, now.timeIntervalSince(lastPublish) >= 1.0 / 40 else { return }
        lastPublish = now
        DispatchQueue.main.async {
            self.levels = out.levels
            self.beat = out.beat
        }
    }

    /// いまの出力先で、音が耳に届くまでの遅れ（秒）。Bluetooth は報告値が小さめなので最低 0.2 秒とみる
    private static func currentOutputDelay() -> TimeInterval {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr
        else { return 0.05 }

        func u32(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> UInt32 {
            var v: UInt32 = 0
            var s = UInt32(MemoryLayout<UInt32>.size)
            var a = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &s, &v) == noErr ? v : 0
        }
        var rate: Float64 = 48_000
        var rs = UInt32(MemoryLayout<Float64>.size)
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectGetPropertyData(device, &ra, 0, nil, &rs, &rate)

        let frames = Double(u32(kAudioDevicePropertyLatency) + u32(kAudioDevicePropertySafetyOffset)
                            + u32(kAudioDevicePropertyBufferFrameSize))
        var delay = frames / max(rate, 1)
        let transport = u32(kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal)
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE {
            delay = max(delay, 0.2)
        }
        return min(max(delay, 0.02), 0.5)
    }
}
