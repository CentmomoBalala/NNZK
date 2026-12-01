import Foundation

/// ZeekrBridge 的 JS 接口实现（对应 Android MainActivity 的 @JavascriptInterface 集合）
/// 网页零改动：JS 侧仍是 window.ZeekrBridge.xxx() 同步返回字符串，
/// 由注入的 prompt() 垫片转发到这里。
final class Bridge {

    static let shared = Bridge()

    let client = ZeekrClient()
    var baseURLStr = "http://127.0.0.1:0"
    private var lastJson: String = "{}"
    private var pollTimer: Timer?
    private var polling = false

    /// 供 evaluateJavascript 回调用（由 WebView 注入）
    var eval: ((String) -> Void)?

    // ---- 缓存轮询（前台 4 秒真实取数，同 Android fgPoll）----
    func startPolling() {
        guard !polling else { return }
        polling = true
        DispatchQueue.global().async { self.pollOnce() }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            DispatchQueue.global().async { self?.pollOnce() }
        }
    }

    func stopPolling() {
        polling = false
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollOnce() {
        guard client.loggedIn() else { return }
        if let d = try? client.fetchStatusSelfHeal() {
            let s = ZeekrClient.json(d)
            lastJson = s
            js("onNewStatus && onNewStatus(\(s))")
        }
    }

    private func js(_ code: String) {
        DispatchQueue.main.async { [weak self] in
            self?.eval?(code)
        }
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
        case "refresh", "cached":
            if self.client.loggedIn(),
               let d = try? self.client.fetchStatusSelfHeal() {
                lastJson = ZeekrClient.json(d)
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
            DispatchQueue.global().async {
                let r = self.client.controlCar(args.first ?? "")
                self.js("onCarControl && onCarControl(\(r))")
            }
            return "OK"
        case "ctrlRaw":
            guard args.count >= 3 else { return err("args") }
            DispatchQueue.global().async {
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
