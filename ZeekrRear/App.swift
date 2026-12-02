import SwiftUI
import WidgetKit

@main
struct ZeekrRearApp: App {

    private static let server: LocalServer = {
        let root = Bundle.main.resourceURL!.appendingPathComponent("Assets")
        let s = LocalServer(root: root)
        _ = s.start()
        return s
    }()

    init() {
        Bridge.shared.baseURLStr = Self.server.baseURL
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // 跟随系统深浅色：浅色=白底，深色=黑底（与启动页 systemBackground 一致）
                Color(.systemBackground).ignoresSafeArea()
                WebViewBox()          // 满屏；安全区由 --sat/--sab 在页面内补偿
            }
            .ignoresSafeArea()
            // 原生小组件点击 → zeekrctrl://open → 唤起本 App，顺便刷一次车况
            .onOpenURL { _ in
                Bridge.shared.kickFetch()
                // 人刚从小组件点进来：顺手让它重跑一次，把最新数据画出来
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }
}
