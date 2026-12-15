import SwiftUI
import UIKit

// MARK: - 配色（日间银白底深字 / 夜间黑底浅字，随系统自动切换）

enum ZC {
    /// 动态色：浅色模式 = 银白底深色系，深色模式 = 黑底浅色系
    private static func dyn(_ light: UInt32, _ dark: UInt32, alpha: Double = 1) -> Color {
        Color(uiColor: UIColor { trait in
            let h = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((h >> 16) & 0xFF) / 255,
                green: CGFloat((h >> 8) & 0xFF) / 255,
                blue: CGFloat(h & 0xFF) / 255,
                alpha: alpha
            )
        })
    }

    static let text = dyn(0x1c222a, 0xf2f4f7)              // 主文字（日=炭黑 / 夜=近白）
    static let gray = dyn(0x5a6472, 0xb6c0cc)              // 次文字
    static let gray2 = dyn(0x8a94a3, 0x7e8896)             // 弱文字
    static let green = dyn(0x2f8f5b, 0x8ee9bf)             // 用电绿
    static let greenSoft = dyn(0x2f8f5b, 0xc4f0d8)
    static let blue = dyn(0x2f5fe0, 0x8ea7ff)              // 电量蓝
    static let track = dyn(0x1c222a, 0xf2f4f7, alpha: 0.15) // 进度槽
    static let pillBg = dyn(0x1c222a, 0xf2f4f7, alpha: 0.08) // 胶囊底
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


struct ZeekrWidgetView: View {

    let entry: ZWEntry

    private var d: ZWData? { entry.data }

    var body: some View {
        ZStack {
            // 不画材质，玻璃交给系统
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
                        Text("暂无数据").font(.system(size: 13, weight: .medium)).foregroundColor(ZC.gray)
                        Text(hint(entry.note))
                            .font(.system(size: 10))
                            .foregroundColor(ZC.gray2)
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
    }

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
            // 白色字标按前景色着色：日间深字 / 夜间浅字自动适配
            Image(uiImage: img)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundColor(ZC.text)
                .frame(width: 100)
        } else {
            Text("Z E E K R")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(ZC.text)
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
                Text("007GT").font(.system(size: 26, weight: .bold)).foregroundColor(ZC.gray)
                Spacer(minLength: 0)
            }
        }
    }

    /// 状态胶囊（锁车 / 哨兵同款）
    private func pill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(ZC.pillBg))
    }

    private func mainRow(_ d: ZWData) -> some View {
        HStack(alignment: .bottom, spacing: 5) {
            Text(d.rangeKm)
                .font(.system(size: 50, weight: .bold))
                .foregroundColor(ZC.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.bottom, -2)

            Text("km")
                .font(.system(size: 15))
                .foregroundColor(ZC.gray)
                .padding(.bottom, 8)

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 5) {
                    pill(d.locked ? "锁车" : "未上锁", d.locked ? ZC.gray : ZC.greenSoft)
                    // 哨兵状态胶囊：开=绿（警戒中）/ 关=灰
                    pill(d.sentryOn == nil ? "哨兵 --" : (d.sentryOn! ? "哨兵 开" : "哨兵 关"),
                         d.sentryOn == true ? ZC.greenSoft : ZC.gray)
                }

                if d.charging, let rm = d.remainingMinutes {
                    Text("约 \(Int(rm.rounded())) 分钟")
                        .font(.system(size: 9))
                        .foregroundColor(ZC.greenSoft)
                }

                Text("电量 \(d.percent)%")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(ZC.text)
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
                .foregroundColor(ZC.gray)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(d.clock)
                .font(.system(size: 9))
                .foregroundColor(ZC.gray2)
                .lineLimit(1)
        }
    }
    
}
