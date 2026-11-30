import Foundation
import Network

/// 本机静态文件服务：127.0.0.1 随机端口，服务打包进 App 的 Assets 目录。
/// WKWebView 不允许 file:// XHR，Laya 的 .lh/.obj 加载必须走 http。
final class LocalServer {

    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private let root: URL

    init(root: URL) { self.root = root }

    @discardableResult
    func start() -> Bool {
        guard let p = try? NWParameters.tcp,
              let l = try? NWListener(using: p, on: .any) else { return false }
        listener = l
        l.newConnectionHandler = { [weak self] conn in
            self?.handle(conn)
        }
        l.stateUpdateHandler = { [weak self] state in
            if case .ready = state, let p = self?.listener?.port?.rawValue {
                self?.port = p
            }
        }
        l.start(queue: DispatchQueue(label: "zeekr.localserver"))
        // 等端口就绪
        for _ in 0..<50 where port == 0 { Thread.sleep(forTimeInterval: 0.05) }
        return port != 0
    }

    var baseURL: String { "http://127.0.0.1:\(port)" }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: DispatchQueue(label: "zeekr.conn"))
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, _, _ in
            guard let self = self, let data = data,
                  let req = String(data: data, encoding: .utf8) else {
                conn.cancel(); return
            }
            let line = req.components(separatedBy: "\r\n").first ?? ""
            let parts = line.components(separatedBy: " ")
            guard parts.count >= 2 else { conn.cancel(); return }
            var path = parts[1].components(separatedBy: "?").first ?? "/"
            path = path.removingPercentEncoding ?? path
            if path == "/api/call" {
                let sep = "\r\n\r\n"
                let bodyStr = req.components(separatedBy: sep).dropFirst().joined(separator: sep)
                let obj = (try? JSONSerialization.jsonObject(with: Data(bodyStr.utf8))) as? [String: Any]
                let method = obj?["m"] as? String ?? ""
                let args = (obj?["a"] as? [Any]) ?? []
                let out = Bridge.shared.call(method, args.map { String(describing: $0) })
                var head = "HTTP/1.1 200 OK\r\n"
                head += "Content-Type: text/plain; charset=utf-8\r\n"
                head += "Cache-Control: no-store\r\n"
                head += "Content-Length: " + String(out.utf8.count) + "\r\n\r\n"
                var o = Data(head.utf8)
                o.append(Data(out.utf8))
                conn.send(content: o, completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            if path == "/" { path = "/zeekr-app.html" }
            let fileURL = self.root.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            // 防目录穿越
            let safe = fileURL.standardizedFileURL.path.hasPrefix(self.root.standardizedFileURL.path)
            var body = Data()
            var status = "200 OK"
            if !safe || !FileManager.default.fileExists(atPath: fileURL.path) {
                status = "404 NOT FOUND"
                body = Data("not found".utf8)
            } else {
                body = (try? Data(contentsOf: fileURL)) ?? Data()
            }
            let mime = LocalServer.mimeType(fileURL.pathExtension)
            let head = "HTTP/1.1 \(status)\r\nContent-Type: \(mime)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var out = Data(head.utf8)
            out.append(body)
            conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    static func mimeType(_ ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js": return "application/javascript"
        case "css": return "text/css"
        case "json": return "application/json"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "obj": return "text/plain"
        case "lh", "lm": return "application/octet-stream"
        case "wav": return "audio/wav"
        case "mp3": return "audio/mpeg"
        default: return "application/octet-stream"
        }
    }
}
