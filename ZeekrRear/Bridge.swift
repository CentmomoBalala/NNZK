import Foundation

/// ZeekrBridge 的 JS 接口实现（对应 Android MainActivity 的 @JavascriptInterface 集合）
/// 网页零改动：JS 侧仍是 window.ZeekrBridge.xxx() 同步返回字符串，
/// 由注入的 prompt() 垫片转发到这里。
final class Bridge {

    static let shared = Bridge()

    let client = ZeekrClient()
    var baseURLStr = "http://127.0.0.1:0"

    /// 供 evaluateJavascript 回调用（由 WebView 注入）
    var eval: ((String) -> Void)?

    // ---- 跨线程状态：LocalServer 连接队列 / 取数线程 / 主线程都会碰 ----
    private let lock = NSLock()
    private var _lastJson: String = "{}"
    private var inFlight = false
    private var pollTimer: Timer?
    private var polling = false

    /// 取数串成一条队（同一时刻只有一次在飞）。
    /// 控车不排这条队：指令不该等一次取数往返（与安卓各走线程池的语义一致）。
    private let workQ = DispatchQueue(label: "zeekr.fetch.q", qos: .utility)

    private var lastJson: String {
        get { lock.lock(); defer { lock.unlock() }; return _lastJson }
        set { lock.lock(); _lastJson = newValue; lock.unlock() }
    }

    /// 是否已经有真实数据（冷启动判断用）
    private var hasData: Bool { lastJson != "{}" }

    // ---- 缓存轮询（前台 4 秒兜底；页面自己的 refresh 才是主驱动）----
    func startPolling() {
        guard !polling else { return }
        polling = true
        DispatchQueue.global().async { self.kickFetch() }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            self?.kickFetch()
        }
    }

    func stopPolling() {
        polling = false
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// 异步取数（对齐 Android 的 refreshAsync：立即返回，结果回推页面）。
    /// 之前这里是在 /api/call 连接队列上同步跑一次网络请求，
    /// 而 JS 侧用的是同步 XHR —— 一次取数多久，WKWebView 的 JS 线程就被冻多久，
    /// 表现就是 3D 运镜"每隔 2 秒卡一下"。现在取数移到后台线程，页面靠 onNativeData 收结果。
    func kickFetch() {
        guard client.loggedIn() else { return }
        lock.lock()
        if inFlight { lock.unlock(); return }   // 同一时刻只允许一次在飞
        inFlight = true
        lock.unlock()

        workQ.async { [weak self] in
            guard let self = self else { return }
            if let d = try? self.client.fetchStatusSelfHeal() {
                let s = ZeekrClient.json(d)
                self.lastJson = s
                // 与安卓一致的回推入口
                self.js("(window.onNativeData||function(){})(" + s + ")")
                // 关键：推到 ECS relay，小组件 /api/widget 才读得到（否则登录多少次都"暂无数据"）
                self.pushToRelay(s)
            }
            self.lock.lock(); self.inFlight = false; self.lock.unlock()
        }
    }

    private func js(_ code: String) {
        DispatchQueue.main.async { [weak self] in
            self?.eval?(code)
        }
    }

    /// 把取数结果推到 ECS relay（阿里云 8.133.211.86），小组件从那里读
    private func pushToRelay(_ json: String) {
        guard let url = URL(string: "http://8.133.211.86:8000/api/upload?slot=default") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(json.utf8)
        URLSession.shared.dataTask(with: req).resume()
    }

    // ---- JS 桥方法（prompt 垫片按名字分发）----

    func call(_ method: String, _ args: [String]) -> String {
        switch method {
        case "requestCode":
            guard let phone = args.first else { return err("phone") }
            return wrap { try ZeekrClient.json(self.client.sendSms(phone, args.count > 1 ? args[1] : "86")) }
        case "loginByCode":
            guard args.count >= 2 else { return err("args") }
            return wrap {
                try self.client.login(args[0], args[1], args.count > 2 ? args[2] : "86")
                return "{\"ok\":true}"
            }
        case "loginByPwd":
            return "{\"ok\":false,\"msg\":\"iOS 版暂仅支持短信登录\"}"
        case "refresh":
            // 立即返回缓存；真实取数走后台线程，完成后 onNativeData 回推。
            // 绝不能在这里同步取数：JS 是同步 XHR，会把 3D 渲染线程一起冻住。
            kickFetch()
            return lastJson
        case "cached":
            // 纯内存读（毫秒级）。仅冷启动、一次数据都没有时同步取一次，避免首帧全是 "--"。
            if !hasData, client.loggedIn() {
                workQ.sync {
                    if !self.hasData, let d = try? self.client.fetchStatusSelfHeal() {
                        self.lastJson = ZeekrClient.json(d)
                    }
                }
            }
            return lastJson
        case "getVehicleStatus":
            return lastJson
        case "setAmapKey":
            UserDefaults.standard.set(args.first ?? "", forKey: "amap_key")
            return "OK"
        case "getAmapKey":
            return UserDefaults.standard.string(forKey: "amap_key") ?? ZeekrClient.DEFAULT_AMAP_KEY
        case "carControl":
            // 控车走独立线程：不排在取数后面，否则指令要等一次网络往返
            DispatchQueue.global(qos: .userInitiated).async {
                let r = self.client.controlCar(args.first ?? "")
                self.js("onCarControl && onCarControl(\(r))")
            }
            return "OK"
        case "ctrlRaw":
            guard args.count >= 3 else { return err("args") }
            DispatchQueue.global(qos: .userInitiated).async {
                let r = self.client.rawMulti(args[0], args[1], args[2])
                self.js("onCtrlRaw && onCtrlRaw(\(r))")
            }
            return "OK"
        case "readAsset":
            return readAsset(args.first ?? "")
        case "goDashboard":
            DispatchQueue.main.async {
                if let wv = WebViewBox.current,
                   let u = URL(string: "\(self.baseURLStr)/zeekr-app.html") {
                    wv.load(URLRequest(url: u))
                }
            }
            return "{\"ok\":true}"
        case "vin":
            return client.vin ?? ""
        case "logout":
            client.logout()
            lastJson = "{}"
            return "OK"
        case "diagPath":
            return "ios-no-diag-file"
        default:
            return err("unknown method [\(method)] args=\(args.count)")
        }
    }

    private func wrap(_ f: () throws -> String) -> String {
        do { return try f() }
        catch { return "{\"ok\":false,\"msg\":\"\(error.localizedDescription.replacingOccurrences(of: "\"", with: "'"))\"}" }
    }

    private func err(_ m: String) -> String { "{\"ok\":false,\"msg\":\"\(m)\"}" }

    /// 读打包资源 → UTF-8 文本（与 Android readAsset 语义一致；TYR.obj 等文本件用）
    private func readAsset(_ name: String) -> String {
        let base = Bundle.main.resourceURL!.appendingPathComponent("Assets")
        let url = base.appendingPathComponent(name)
        guard let d = try? Data(contentsOf: url) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}
