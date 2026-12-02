import SwiftUI
import UIKit

// MARK: - 配色（与 Scriptable 版 / 网页版一致）

enum ZC {
    static let text = Color(hex: 0xf2f8fc)
    static let gray = Color(hex: 0x8496a9)
    static let gray2 = Color(hex: 0x6b7d90)
    static let green = Color(hex: 0x2fd98c)
    static let greenSoft = Color(hex: 0x8ee9bf)
    static let blue = Color(hex: 0x3d7ff0)
    static let track = Color(hex: 0x243140)
    static let solidBg = Color(hex: 0x101a26)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

// MARK: - 4×4 布局（比例照搬 Scriptable 版：logo 右上 → 车图 → 续航/电量 → 进度条 → 位置时间）


/// UIKit 毛玻璃（UIVisualEffectView）。SwiftUI 的 .ultraThinMaterial 在 WidgetKit 里常被系统压成白块，
/// UIKit 的 UIVisualEffectView 不受这个限制，是 KOCO 那种透壁纸玻璃的正确做法。
struct ZWBlur: UIViewRepresentable {
    var style: UIBlurEffect.Style = .systemUltraThinMaterial
    func makeUIView(context: Context) -> UIVisualEffectView {
        let v = UIVisualEffectView(effect: UIBlurEffect(style: style))
        v.backgroundColor = .clear
        return v
    }
    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {}
}

struct ZeekrWidgetView: View {

    let entry: ZWEntry

    private var d: ZWData? { entry.data }

    var body: some View {
        ZStack {
            // 玻璃层：UIKit UIVisualEffectView（SwiftUI 材质在 widget 里被系统压白，UIKit 不会）
            ZWBlur(style: .systemUltraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.2), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.1), radius: 10)
        VStack(alignment: .leading, spacing: 0) {

            // 顶行：右侧 ZEEKR 字标
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                logoView
            }

            if let d = d {
                Spacer(minLength: 4)
                carView
                Spacer(minLength: 4)
                mainRow(d)
                barView(d).padding(.top, 10)
                bottomRow(d).padding(.top, 8)
            } else {
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    VStack(spacing: 6) {
                        Text("暂无数据").font(.system(size: 13, weight: .medium)).shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.gray)
                        Text(hint(entry.note))
                            .font(.system(size: 10))
                            .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.gray2)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 15)
        .padding(.bottom, 14)
    }
    }   // body 闭合（ZStack 玻璃层 + VStack）

    // MARK: 部件

    /// 失败时给一句能照着做的话，别只甩一个 HTTP 码
    private func hint(_ note: String?) -> String {
        guard let n = note else { return "点开「极氪车控」App 刷新一次" }
        if n.contains("登录") { return "未登录：打开「极氪车控」App 登录一次" }
        return n
    }

    @ViewBuilder
    private var logoView: some View {
        if let img = ZWImage.load("zeekr-logo") {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(width: 100)
        } else {
            Text("Z E E K R")
                .font(.system(size: 13, weight: .medium))
                .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.text)
        }
    }

    @ViewBuilder
    private var carView: some View {
        if let img = ZWImage.load("car") {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 150)
                .opacity(0.96)
        } else {
            HStack {
                Spacer(minLength: 0)
                Text("007GT").font(.system(size: 26, weight: .bold)).shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.gray)
                Spacer(minLength: 0)
            }
        }
    }

    private func mainRow(_ d: ZWData) -> some View {
        HStack(alignment: .bottom, spacing: 5) {
            Text(d.rangeKm)
                .font(.system(size: 50, weight: .bold))
                .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.bottom, -2)

            Text("km")
                .font(.system(size: 15))
                .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.gray)
                .padding(.bottom, 8)

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                Text(d.locked ? "锁车" : "未上锁")
                    .font(.system(size: 11, weight: .medium))
                    .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(d.locked ? ZC.gray : ZC.greenSoft)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.13)))

                if d.charging, let rm = d.remainingMinutes {
                    Text("约 \(Int(rm.rounded())) 分钟")
                        .font(.system(size: 9))
                        .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.greenSoft)
                }

                Text("电量 \(d.percent)%")
                    .font(.system(size: 15, weight: .bold))
                    .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.green)
            }
        }
    }

    private func barView(_ d: ZWData) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ZC.track)
                Capsule()
                    .fill(d.charging ? ZC.green : ZC.blue)
                    .frame(width: max(6, geo.size.width * CGFloat(min(100, max(0, d.percent))) / 100))
            }
        }
        .frame(height: 6)
    }

    private func bottomRow(_ d: ZWData) -> some View {
        HStack(spacing: 6) {
            Text(d.stale ? d.place + "（非实时）" : d.place)
                .font(.system(size: 10))
                .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.gray)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(d.clock)
                .font(.system(size: 9))
                .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 1).foregroundColor(ZC.gray2)
                .lineLimit(1)
        }
    }
    }
