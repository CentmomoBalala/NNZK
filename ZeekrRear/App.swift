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
        Bridge.shared.baseURLStr = Self.server.baseURL
    }

    var body: some Scene {
        WindowGroup {
            GeometryReader { geo in
                ZStack {
                    if ready {
                        WebViewBox()
                            .frame(width: geo.size.width, height: geo.size.height)
                    } else {
                        Color(red: 0.05, green: 0.08, blue: 0.12)
                        Text("极氪背屏")
                            .foregroundColor(.white)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .ignoresSafeArea()
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { ready = true }
            }
        }
    }
}
