import SwiftUI
import UIKit
import WebKit

/// WKWebView 容器。
/// WKWebView 直接当控制器的根视图（view = webView），尺寸由外层布局给定，
/// 不再手动钉 frame（钉 frame 会和安全区打架，导致状态栏被内容盖住）。
struct WebViewBox: UIViewControllerRepresentable {

    static var current: WKWebView?

    func makeUIViewController(context: Context) -> WebHostController {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.addUserScript(WKUserScript(
            source: Self.shim, injectionTime: .atDocumentStart, forMainFrameOnly: false))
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

        WebViewBox.current = wv
        Bridge.shared.eval = { [weak wv] code in wv?.evaluateJavaScript(code, completionHandler: nil) }

        let target = URL(string: "\(Bridge.shared.baseURLStr)/zeekr-app.html")
        DispatchQueue.main.async {
            if let url = target { wv.load(URLRequest(url: url)) }
            Bridge.shared.startPolling()
        }
        return WebHostController(webView: wv)
    }

    func updateUIViewController(_ vc: WebHostController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// 垫片：
    /// ① 长按不出系统菜单（contextmenu / touch-callout / 图片拖拽）
    /// ② ZeekrBridge 走本地 HTTP 同步调用（含 goDashboard）
    static let shim = """
    (function(){
      function killMenu(){
        try{
          document.addEventListener('contextmenu', function(e){ e.preventDefault(); return false; }, true);
          var st=document.createElement('style');
          st.textContent='*{-webkit-touch-callout:none!important;-webkit-user-drag:none!important;}'
            +'input,textarea{-webkit-user-select:text!important;user-select:text!important;}';
          (document.head||document.documentElement).appendChild(st);
        }catch(e){}
      }
      if(document.readyState==='loading'){ document.addEventListener('DOMContentLoaded', killMenu); } else { killMenu(); }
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
       'setAmapKey','getAmapKey','carControl','ctrlRaw','readAsset','vin','logout','diagPath','goDashboard'
      ].forEach(function(m){
        window.ZeekrBridge[m] = function(){ return call(m, Array.prototype.slice.call(arguments)); };
      });
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {

        /// 长按链接/图片不弹预览菜单（iOS 13+）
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

/// 只负责把 WKWebView 当根视图（尺寸交给外层布局，含安全区）
final class WebHostController: UIViewController {

    let webView: WKWebView

    init(webView: WKWebView) {
        self.webView = webView
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = webView
    }
}
