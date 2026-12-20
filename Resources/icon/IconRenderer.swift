// アプリアイコンを描いて PNG に書き出す（swiftc -parse-as-library で単体実行）
import SwiftUI
import AppKit

/// 上の両角が外へ反り、下の両角が丸い、ノッチの形（アプリ本体と同じ）
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    func path(in r: CGRect) -> Path {
        let t = topRadius
        let b = min(bottomRadius, r.height - t, (r.width - 2 * t) / 2)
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

struct Icon: View {
    // macOS のアイコンの決まり：1024 の中に 824 の角丸四角、角の丸みは約 185
    let size: CGFloat = 1024
    let tile: CGFloat = 824
    let warm = Color(red: 1.0, green: 0.55, blue: 0.35)
    let pink = Color(red: 0.98, green: 0.36, blue: 0.55)

    var body: some View {
        ZStack {
            // 画面：夜明けのような深い色のグラデーション
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.18, blue: 0.42),
                                              Color(red: 0.42, green: 0.22, blue: 0.52),
                                              Color(red: 0.95, green: 0.45, blue: 0.45)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(
                    // 島の下にじんわり広がる光
                    RadialGradient(colors: [pink.opacity(0.55), .clear], center: UnitPoint(x: 0.5, y: 0.3),
                                   startRadius: 10, endRadius: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
                )
                .overlay(
                    // 縁の細いハイライト
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 3)
                )
                .frame(width: tile, height: tile)
                .overlay(alignment: .top) { island }
                .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
        }
        .frame(width: size, height: size)
    }

    /// 画面のいちばん上のメニューバー（左右に小さな項目）
    var menuBar: some View {
        ZStack {
            Rectangle().fill(.white.opacity(0.12))
            HStack(spacing: 22) {
                ForEach([46, 70, 58], id: \.self) { w in
                    Capsule().fill(.white.opacity(0.55)).frame(width: CGFloat(w), height: 16)
                }
                Spacer()
                ForEach([30, 30, 64], id: \.self) { w in
                    Capsule().fill(.white.opacity(0.55)).frame(width: CGFloat(w), height: 16)
                }
            }
            .padding(.horizontal, 110)
        }
        .frame(height: 76)
    }

    /// 画面の上のふちから張り出す黒い島（中に曲のジャケットと音のバー）
    var island: some View {
        ZStack {
            NotchShape(topRadius: 34, bottomRadius: 92)
                .fill(.black)
                .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
            HStack(spacing: 0) {
                // ジャケット
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(LinearGradient(colors: [warm, pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 112, height: 112)
                    .overlay(
                        Circle().fill(.white.opacity(0.9)).frame(width: 34, height: 34)
                            .overlay(Circle().fill(pink).frame(width: 12, height: 12))
                    )
                Spacer()
                // 音のバー
                HStack(alignment: .bottom, spacing: 16) {
                    ForEach([0.45, 0.85, 0.6, 1.0], id: \.self) { h in
                        Capsule().fill(LinearGradient(colors: [warm, pink], startPoint: .top, endPoint: .bottom))
                            .frame(width: 18, height: 92 * h)
                    }
                }
                .frame(height: 92, alignment: .bottom)
            }
            .padding(.leading, 34 + 44)
            .padding(.trailing, 34 + 50)
            .padding(.top, 8)
        }
        .frame(width: 540, height: 210)
    }
}

@main
struct Main {
    static func main() {
        MainActor.assumeIsolated {
            let out = CommandLine.arguments[1]
            let r = ImageRenderer(content: Icon())
            r.scale = 1
            let rep = NSBitmapImageRep(data: r.nsImage!.tiffRepresentation!)!
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
        }
    }
}
