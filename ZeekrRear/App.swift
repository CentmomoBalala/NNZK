import SwiftUI

@main
struct ZeekrRearApp: App {

    @State private var ready = false
    private static let server: LocalServer = {
        let root = Bundle.main.resourceURL!.appendingPathComponent("Assets")
        let s = LocalServer(root: root)
        _ = s.start()
        return s
    }()

    init() {
        _ = Self.server
        Bridge.shared.baseURLStr = Self.server.baseURL
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if ready {
                    WebViewBox()
                        .ignoresSafeArea()
                } else {
                    Color(red: 0.05, green: 0.08, blue: 0.12)
                        .ignoresSafeArea()
                    Text("极氪背屏")
                        .foregroundColor(.white)
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { ready = true }
            }
        }
    }
}
