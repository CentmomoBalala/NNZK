import Foundation
import WidgetKit
import SwiftUI
import UIKit

// MARK: - 配置（与 Scriptable 版共用同一份 relay 接口，改这里即可）

enum ZWConfig {
    static let relay = "http://8.133.211.86:8000"   // 阿里云 ECS（宝塔）跑 server.py
    static let key = "zeekr-own-key"
    static let sharecode = "LHWESWSEDR"
    static let slot = "widget"

    /// 期望刷新间隔（分钟）。WidgetKit 只是"尽量满足"，实际由系统预算决定（约 40~70 次/天）。
    static let refreshMinutes = 15

    /// 扩展总时长约 30s，单次请求不能久等，否则被系统掐掉后更不愿排刷新
    static let fetchTimeout: TimeInterval = 8

    /// 点小组件 → 唤起主 App（对应 Info.plist 的 CFBundleURLSchemes）
    static let tapURL = URL(string: "zeekrctrl://open")!

    static var query: String {
        "key=\(key)&sharecode=\(sharecode)&slot=\(slot)"
    }
}

// MARK: - 数据模型

/// relay /api/widget 的返回值。这里用 JSONSerialization 而不是 Codable：
/// 接口里 range 是 "429 km" 字符串、percent 是数字、remaining_minutes 是 Double，
/// 字段还经常增删，强类型解码一旦类型漂移就整块挂掉。
struct ZWData {
    var percent: Int = 0
    var rangeKm: String = "--"
    var charging: Bool = false
    var remainingMinutes: Double? = nil
    var locked: Bool = true
    /// 哨兵状态：body.sentry "开启"/"关闭"（GRIC vstdModeStatus 注入），sentinel.on 布尔兜底
    var sentryOn: Bool? = nil
    var place: String = "--"
    var clock: String = "--"
    /// 联网失败、退回上次缓存时为 true
    var stale: Bool = false
    /// 只有取数失败且没有缓存时才有值
    var err: String? = nil

    static let placeholder = ZWData(
        percent: 82, rangeKm: "429", charging: false, remainingMinutes: 2047,
        locked: true, sentryOn: true, place: "上海市浦东新区唐镇唐兴路 395 号", clock: "15:58"
    )

    static func parse(_ o: [String: Any]) -> ZWData? {
        guard let b = o["battery"] as? [String: Any] else { return nil }
        var d = ZWData()

        d.percent = num(b["percent"]).map { Int($0.rounded()) } ?? 0
        if let s = b["range"] as? String {
            d.rangeKm = digits(s)
        } else if let n = num(b["range"]) {
            d.rangeKm = String(Int(n.rounded()))
        }
        d.charging = (b["charging"] as? Bool) ?? false
        d.remainingMinutes = num(b["remaining_minutes"])

        if let body = o["body"] as? [String: Any], let door = body["door"] as? String {
            d.locked = (door != "未上锁")
        }
        if let body = o["body"] as? [String: Any], let s = body["sentry"] as? String {
            d.sentryOn = (s == "开启")
        } else if let sn = o["sentinel"] as? [String: Any], let b = sn["on"] as? Bool {
            d.sentryOn = b
        }
        if let info = o["info"] as? [String: Any] {
            d.place = (info["place"] as? String) ?? (info["location"] as? String) ?? "--"
        }
        // 右下角用 relay 的"数据更新时间 updated"（车机 update_clock 是车机时钟，会跳且不准）
        let rawClock = (o["updated"] as? String) ?? ((o["info"] as? [String: Any])?["update_clock"] as? String) ?? "--"
        d.clock = rawClock.replacingOccurrences(of: " 实时", with: "")
        return d
    }

    /// "429 km" → "429"；"-- km" → "--"
    private static func digits(_ s: String) -> String {
        let v = String(s.filter { $0.isNumber || $0 == "." })
        return v.isEmpty ? "--" : v
    }

    static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String {
            let t = s.filter { $0.isNumber || $0 == "." || $0 == "-" }
            if let d = Double(t) { return d }
        }
        return nil
    }
}

// MARK: - 缓存（小组件自己的容器，不需要 App Group）

enum ZWCache {
    private static let key = "zeekr_widget_cache_v1"

    static func save(_ raw: Data) {
        UserDefaults.standard.set(raw, forKey: key)
    }

    static func load() -> ZWData? {
        guard let raw = UserDefaults.standard.data(forKey: key),
              let any = try? JSONSerialization.jsonObject(with: raw),
              let obj = any as? [String: Any] else { return nil }
        return ZWData.parse(obj)
    }
}

// MARK: - 取数

enum ZWAPI {

    /// 只请求一次，不重试：重试会把扩展时间打满，iOS 之后更不愿意给刷新机会
    static func load() async -> (ZWData?, String?) {
        let ts = Int(Date().timeIntervalSince1970)
        guard let url = URL(string: "\(ZWConfig.relay)/api/widget?\(ZWConfig.query)&_=\(ts)") else {
            return (ZWCache.load(), "URL 构造失败")
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = ZWConfig.fetchTimeout
        req.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0

            if let any = try? JSONSerialization.jsonObject(with: data),
               let obj = any as? [String: Any] {
                if let d = ZWData.parse(obj) {
                    ZWCache.save(data)
                    return (d, nil)
                }
                // 结构里没有 battery：分清是 relay 空数据还是字段不符
                let msg: String
                if obj.isEmpty {
                    msg = "relay 暂无数据（请在 App 内登录取数）"
                } else if let m = (obj["msg"] as? String) ?? (obj["err"] as? String) {
                    msg = m
                } else {
                    msg = "响应异常 (HTTP \(code))：字段不符"
                }
                var cached = ZWCache.load()
                cached?.stale = true
                cached?.err = msg
                return (cached, msg)
            }

            var cached = ZWCache.load()
            cached?.stale = true
            cached?.err = "响应不是 JSON (HTTP \(code))"
            return (cached, "响应不是 JSON (HTTP \(code))")

        } catch {
            var cached = ZWCache.load()
            cached?.stale = true
            cached?.err = "请求失败"
            return (cached, "请求失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - 图片资源（随包打进去，不再为取图花扩展时间）

enum ZWImage {
    static func load(_ name: String) -> UIImage? {
        let bundle = Bundle.main
        if let u = bundle.url(forResource: name, withExtension: "png"),
           let i = UIImage(contentsOfFile: u.path) {
            return i
        }
        // 兜底：万一 Xcode 把资源拷成了子目录
        if let u = bundle.url(forResource: name, withExtension: "png", subdirectory: "Resources"),
           let i = UIImage(contentsOfFile: u.path) {
            return i
        }
        return UIImage(named: name)
    }
}

// MARK: - Timeline

struct ZWEntry: TimelineEntry {
    let date: Date
    let data: ZWData?
    let note: String?
}

struct ZWProvider: TimelineProvider {

    func placeholder(in context: Context) -> ZWEntry {
        ZWEntry(date: Date(), data: .placeholder, note: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (ZWEntry) -> Void) {
        if context.isPreview {
            completion(ZWEntry(date: Date(), data: .placeholder, note: nil))
            return
        }
        if let cached = ZWCache.load() {
            completion(ZWEntry(date: Date(), data: cached, note: nil))
            return
        }
        Task {
            let (d, note) = await ZWAPI.load()
            completion(ZWEntry(date: Date(), data: d, note: note))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ZWEntry>) -> Void) {
        Task {
            let (d, note) = await ZWAPI.load()
            let next = Date().addingTimeInterval(Double(ZWConfig.refreshMinutes) * 60)
            let entry = ZWEntry(date: Date(), data: d, note: note)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

// MARK: - Widget

struct ZeekrStatusWidget: Widget {
    let kind = "ZeekrStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ZWProvider()) { entry in
            ZeekrWidgetView(entry: entry)
                .zeekrWidgetGlass()
                .widgetURL(ZWConfig.tapURL)
        }
        .configurationDisplayName("极氪车况")
        .description("续航、电量、锁车状态与位置")
        .supportedFamilies([.systemLarge])
    }
}

// MARK: - 背景（日间银白渐变 / 夜间黑色渐变，随深浅色切换；整体半透明透出壁纸）

struct ZWGlassBackground: View {
    @Environment(\.colorScheme) private var scheme

    /// 背景不透明度：<1 = 半透明，壁纸透出（需 iOS 17+；15/16 系统自带磨砂面板）。
    /// 想更透就调小（如 0.7），想要实心改回 1。
    static let bgAlpha: Double = 0.85

    var body: some View {
        if scheme == .dark {
            // 夜间：黑色渐变
            LinearGradient(
                colors: [Color(hex: 0x262c34), Color(hex: 0x14181d), Color(hex: 0x0b0e12)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .opacity(Self.bgAlpha)
        } else {
            // 日间：银白渐变（下半部加深，渐变更可感）
            LinearGradient(
                colors: [Color(hex: 0xfafbfc), Color(hex: 0xd7dde5), Color(hex: 0xb4bec9)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .opacity(Self.bgAlpha)
        }
    }
}

extension View {
    @ViewBuilder
    func zeekrWidgetGlass() -> some View {
        // iOS 17+ 才支持 containerBackground；deployment target 是 15.0，必须收进 #available
        if #available(iOS 17.0, *) {
            self.containerBackground(for: .widget) {
                ZWGlassBackground()
            }
        } else {
            self
        }
    }
}
