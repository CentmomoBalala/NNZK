import SwiftUI
import UIKit
import WebKit

/// WKWebView 容器。
/// WKWebView 直接当控制器的根视图（view = webView），铺满整屏（含状态栏下方）。
/// 页面内的安全区由 JS 变量 --sat/--sab 补齐，避免状态栏压住内容。
struct WebViewBox: UIViewControllerRepresentable {

    static var current: WKWebView?

    /// 取当前窗口安全区（创建 WKWebView 时窗口已存在）
    static func currentInsets() -> (top: Int, bottom: Int) {
        var t: CGFloat = 59, b: CGFloat = 34
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let win = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
            let i = win.safeAreaInsets
            if i.top > 0 { t = i.top }
            if i.bottom > 0 { b = i.bottom }
        }
        return (Int(t.rounded()), Int(b.rounded()))
    }

    func makeUIViewController(context: Context) -> WebHostController {
        let cfg = WKWebViewConfiguration()
        // 安全区数值在创建时就烘进脚本：首帧就有正确 padding，
        // 不会在入场动画播放中途改 body 内边距（那会造成车模型下跳 + 掉帧）
        let insets = WebViewBox.currentInsets()
        cfg.userContentController.addUserScript(WKUserScript(
            source: Self.shim(sat: insets.top, sab: insets.bottom),
            injectionTime: .atDocumentStart, forMainFrameOnly: false))
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []

        let wv = WKWebView(frame: .zero, configuration: cfg)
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
        // 关闭系统滚动阴影（iOS ScrollView 边界阴影，横贯底部的灰色渐变）
        wv.scrollView.clipsToBounds = true
        wv.scrollView.layer.shadowOpacity = 0
        wv.layer.shadowOpacity = 0

        WebViewBox.current = wv
        Bridge.shared.eval = { [weak wv] code in wv?.evaluateJavaScript(code, completionHandler: nil) }

        let vc = WebHostController(webView: wv)
        context.coordinator.host = vc

        let target = URL(string: "\(Bridge.shared.baseURLStr)/zeekr-app.html")
        DispatchQueue.main.async {
            if let url = target { wv.load(URLRequest(url: url)) }
            Bridge.shared.startPolling()
        }
        return vc
    }

    func updateUIViewController(_ vc: WebHostController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// 垫片：
    /// ① 长按不出系统菜单（禁用文本选择 + callout + 图片拖拽，输入框保留）
    /// ② 安全区补偿（--sat / --sab），页面满屏但不被状态栏/小白条压住
    /// ③ ZeekrBridge 走本地 HTTP 同步调用（含 goDashboard）
    static let shimTemplate = """
    (function(){
      /* 只在顶层文档补安全区；iframe（车模/座舱 3D）必须保持满幅，
         否则画布被压下 59pt，车模会"跑到卡片偏下" */
      var IS_TOP=false;
      try{ IS_TOP=(window.top===window.self); }catch(e){ IS_TOP=false; }
      try{
        var de=document.documentElement;
        if(de){ de.style.setProperty('--sat','__SAT__'); de.style.setProperty('--sab','__SAB__'); }
      }catch(e){}
      var _menuDone=false;
      function killMenu(){
        if(_menuDone) return; _menuDone=true;
        try{
          document.addEventListener('contextmenu', function(e){ e.preventDefault(); return false; }, true);
          var st=document.createElement('style');
          st.textContent=
            '*{-webkit-user-select:none!important;user-select:none!important;'
            +'-webkit-touch-callout:none!important;-webkit-user-drag:none!important;}'
            +'input,textarea,select,[contenteditable="true"]{-webkit-user-select:text!important;user-select:text!important;}'
            +(IS_TOP ? 'body{padding-top:var(--sat,__SAT__)!important;padding-bottom:var(--sab,__SAB__)!important;}' : '');
          (document.head||document.documentElement).appendChild(st);
          if(document.documentElement) document.documentElement.style.setProperty('-webkit-user-select','none','important');
          if(document.body) document.body.style.setProperty('-webkit-user-select','none','important');
        }catch(e){}
      }
      /* documentStart 就注入样式，body 一创建就带着正确 padding，加载后不再改布局 */
      killMenu();
      document.addEventListener('DOMContentLoaded', killMenu);
      window.__sai=function(t,b){
        try{
          var r=document.documentElement.style;
          r.setProperty('--sat', t+'px');
          r.setProperty('--sab', b+'px');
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
      /* 不阻塞 JS 线程的调用：同步 XHR 会把 3D 渲染一起冻住，取数类方法必须走这个 */
      function callAsync(method, args){
        try {
          var x = new XMLHttpRequest();
          x.open('POST', '/api/call', true);
          x.setRequestHeader('Content-Type', 'application/json');
          x.send(JSON.stringify({m: method, a: args || []}));
        } catch(e) {}
      }
      ['requestCode','loginByCode','loginByPwd','refresh','cached','getVehicleStatus',
       'setAmapKey','getAmapKey','carControl','ctrlRaw','readAsset','vin','logout','diagPath','goDashboard'
      ].forEach(function(m){
        window.ZeekrBridge[m] = function(){ return call(m, Array.prototype.slice.call(arguments)); };
      });
      /* refresh 改为异步投递：立即返回，数据由原生 onNativeData 回推。
         调用方（boot 的 1s/4s/12s 定时器、点击定位刷新）都不使用返回值。 */
      window.ZeekrBridge.refresh = function(){
        callAsync('refresh', Array.prototype.slice.call(arguments));
        return '';
      };
    })();
    """

    static func shim(sat: Int, sab: Int) -> String {
        shimTemplate
            .replacingOccurrences(of: "__SAT__", with: "\(sat)px")
            .replacingOccurrences(of: "__SAB__", with: "\(sab)px")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {

        weak var host: WebHostController?

        /// 页面每次加载完成都重推一次安全区：
        /// 首次 push 往往发生在页面还不存在（或 view 尚未 attach，insets=0），变量会丢 →
        /// 表现为"logo 藏在状态栏下"，转一次屏才恢复（转屏会触发 insets 变化并重推）。
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            host?.pushInsets(force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.host?.pushInsets(force: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.host?.pushInsets(force: true)
            }
        }

        /// 长按链接/图片不弹预览菜单
        @available(iOS 13.0, *)
        func webView(_ webView: WKWebView,
                     contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                     completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
            completionHandler(nil)
        }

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

/// 把 WKWebView 当根视图；把安全区数值推给页面（页面用 --sat/--sab 留白）
final class WebHostController: UIViewController {

    let webView: WKWebView
    private var lastInsets = UIEdgeInsets(top: -1, left: -1, bottom: -1, right: -1)

    init(webView: WKWebView) {
        self.webView = webView
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = webView
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        pushInsets(force: true)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        pushInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pushInsets()
    }

    func pushInsets(force: Bool = false) {
        var i = view.safeAreaInsets
        // view 还没 attach 时取窗口的安全区兜底
        if i.top <= 0, let w = view.window { i = w.safeAreaInsets }
        guard i.top > 0 || i.bottom > 0 || force else { return }
        guard force || i != lastInsets else { return }
        lastInsets = i
        let js = "window.__sai&&window.__sai(\(Int(i.top.rounded())),\(Int(i.bottom.rounded())))"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
}
