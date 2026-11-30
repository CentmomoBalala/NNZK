import SwiftUI
import WebKit

/// WKWebView 容器：注入 ZeekrBridge prompt 垫片（同步返回，网页零改动）
/// 注意：SwiftUI 的 UIViewRepresentable 必须用 struct（class 实现会在 _makeView 断言崩溃）
struct WebViewBox: UIViewRepresentable {

    static var current: WKWebView?

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.addUserScript(WKUserScript(
            source: Self.shim, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let wv = WKWebView(frame: UIScreen.main.bounds, configuration: cfg)
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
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
        // 首帧之后再加载页面（离开 SwiftUI 视图构建期，避免启动期重活）
        let target = URL(string: "\(Bridge.shared.baseURLStr)/zeekr-app.html")
        DispatchQueue.main.async {
            if let url = target { wv.load(URLRequest(url: url)) }
            Bridge.shared.startPolling()
        }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if let sv = uiView.superview, uiView.frame != sv.bounds {
            uiView.frame = sv.bounds
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// prompt() 垫片：JS 侧同步调用 → native 分发 → 同步返回字符串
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
      try{
        setTimeout(function(){
          var d=document.createElement('div');
          d.style.cssText='position:fixed;left:4px;top:4px;z-index:99999;background:rgba(255,0,0,.85);color:#fff;font:10px monospace;padding:2px 5px;border-radius:4px;pointer-events:none';
          var vv=window.visualViewport||{};
          d.textContent='win '+window.innerWidth+'x'+window.innerHeight+' | vv '+(vv.width||0)+'x'+(vv.height||0)+' s'+(vv.scale||0)+' | dpr '+window.devicePixelRatio;
          document.body.appendChild(d);
        },800);
      }catch(e){}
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

        /// prompt 拦截 → 桥分发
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
