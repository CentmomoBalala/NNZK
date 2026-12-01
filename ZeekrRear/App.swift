import SwiftUI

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
                Color(red: 0.05, green: 0.08, blue: 0.12).ignoresSafeArea()
                WebViewBox()          // 只吃安全区内空间，状态栏不再被内容盖住
            }
            .preferredColorScheme(.dark)
        }
    }
}
