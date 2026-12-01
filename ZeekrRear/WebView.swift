import SwiftUI
import WebKit

/// WKWebView 容器。
///
/// 之前用 UIViewRepresentable + SwiftUI frame，WebView 一直被按 320x480 布局
/// （SwiftUI 的尺寸提案在某些场景下拿不到真实窗口尺寸）。
/// 现在改成 UIViewControllerRepresentable，并且让 WKWebView **直接当控制器的根视图**
/// （view = webView），尺寸来源变成 UIKit 的窗口，不再经过 SwiftUI 提案。
struct WebViewBox: UIViewControllerRepresentable {

    static var current: WKWebView?

    func makeUIViewController(context: Context) -> WebHostController {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.addUserScript(WKUserScript(
            source: Self.shim, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []

        let wv = WKWebView(frame: UIScreen.main.bounds, configuration: cfg)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = true
        wv.scrollView.bounces = true
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.scrollView.contentInset = .zero
        wv.scrollView.scrollIndicatorInsets = .zero

        WebViewBox.current = wv
        Bridge.shared.eval = { [weak wv] code in wv?.evaluateJavaScript(code, completionHandler: nil) }

        let target = URL(string: "\(Bridge.shared.baseURLStr)/zeekr-app.html")
        DispatchQueue.main.async {
            if let url = target { wv.load(URLRequest(url: url)) }
            Bridge.shared.startPolling()
        }
        return WebHostController(webView: wv)
    }

    func updateUIViewController(_ vc: WebHostController, context: Context) {
        vc.pinToWindowIfNeeded()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// 垫片：① 修 XHR 编码 ② 诊断角标（把原生真实尺寸喂给网页）③ ZeekrBridge 走本地 HTTP 同步调用
    static let shim = """
    (function(){
      try{
        var _open=XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open=function(m,u){
          var rest=Array.prototype.slice.call(arguments,2);
          if(typeof u==='string'){try{u=encodeURI(u);}catch(e){}}
          return _open.apply(this,[m,u].concat(rest));
        };
      }catch(e){}
      window.__zb=function(w,h,sw,sh,sc,fw,fh){
        try{
          var d=document.getElementById('__zbadge');
          if(!d){
            d=document.createElement('div'); d.id='__zbadge';
            d.style.cssText='position:fixed;left:4px;top:4px;z-index:2147483647;background:rgba(255,0,0,.88);color:#fff;font:9px monospace;padding:2px 5px;border-radius:4px;pointer-events:none';
            (document.body||document.documentElement).appendChild(d);
          }
          var vv=window.visualViewport||{};
          d.textContent='css '+window.innerWidth+'x'+window.innerHeight+
            ' | win '+w+'x'+h+' | scr '+sw+'x'+sh+'@'+sc+
            ' | wv '+fw+'x'+fh+
            ' | vv '+Math.round(vv.width||0)+'x'+Math.round(vv.height||0)+' s'+(vv.scale||1)+
            ' | dpr '+window.devicePixelRatio;
        }catch(e){}
      };
      window.ZeekrBridge = window.ZeekrBridge || {};
      function call(method, args){
        try {
          var x = new XMLHttpRequest();
          x.open('POST', '/api/call', false);
          x.setRequestHeader('Content-Type', 'application/json');
          x.send(JSON.stringify({m: method, a: args || []}));
          return x.responseText || '';
        } catch(e) { return '{"ok":false,"msg":"bridge error"}'; }
      }
      ['requestCode','loginByCode','loginByPwd','refresh','cached','getVehicleStatus',
       'setAmapKey','getAmapKey','carControl','ctrlRaw','readAsset','vin','logout','diagPath'
      ].forEach(function(m){
        window.ZeekrBridge[m] = function(){ return call(m, Array.prototype.slice.call(arguments)); };
      });
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {

        /// prompt 拦截 → 桥分发（保留给老页面用）
        func webView(_ webView: WKWebView,
                     runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            guard prompt.hasPrefix("ZB|") else {
                completionHandler(defaultText); return
            }
            let parts = prompt.components(separatedBy: "|")
            guard parts.count >= 3 else { completionHandler(""); return }
            let method = parts[1]
            let argsJson = parts.dropFirst(2).joined(separator: "|")
            let args = (try? ZeekrClient.parseArray(argsJson)) ?? []
            let strArgs = args.map { String(describing: $0) }
            completionHandler(Bridge.shared.call(method, strArgs))
        }
    }
}

/// 只做一件事：保证 WKWebView 的尺寸 = 窗口尺寸，并把真实尺寸回报给页面角标。
final class WebHostController: UIViewController {

    let webView: WKWebView
    private var lastReported = CGSize.zero
    private var pinCount = 0

    init(webView: WKWebView) {
        self.webView = webView
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// WebView 直接当根视图：尺寸由 UIKit 窗口决定，绕开 SwiftUI 的尺寸提案
    override func loadView() {
        view = webView
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        pinToWindowIfNeeded(force: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinToWindowIfNeeded()
        reportSizes()
    }

    override func viewWillTransition(to size: CGSize,
                                     with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.pinToWindowIfNeeded(force: true)
            self?.reportSizes(force: true)
        }
    }

    /// 只在"窗口尺寸 ≠ 视图尺寸"时纠正，且最多纠正 3 次，避免和 SwiftUI 布局系统来回拉扯
    func pinToWindowIfNeeded(force: Bool = false) {
        guard let win = view.window else { return }
        let b = win.bounds
        guard b.width > 1, b.height > 1 else { return }
        guard force || view.frame != b else { return }
        guard pinCount < 3 else { return }
        pinCount += 1
        view.frame = b
    }

    func reportSizes(force: Bool = false) {
        guard let win = view.window else { return }
        let b = win.bounds
        guard b.width > 1, b.height > 1 else { return }
        guard force || b.size != lastReported else { return }
        lastReported = b.size

        let scene = win.windowScene
        let screen = scene?.screen.bounds ?? UIScreen.main.bounds
        let scale = scene?.screen.scale ?? UIScreen.main.scale
        let w = Int(b.width.rounded()), h = Int(b.height.rounded())
        let sw = Int(screen.width.rounded()), sh = Int(screen.height.rounded())
        let fw = Int(webView.frame.width.rounded()), fh = Int(webView.frame.height.rounded())
        let js = "window.__zb&&window.__zb(\(w),\(h),\(sw),\(sh),\(scale),\(fw),\(fh))"

        for delay in [1.0, 2.5, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.webView.evaluateJavaScript(js, completionHandler: nil)
            }
        }
    }
}
