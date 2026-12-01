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

    // MARK: - 连接处理

    private func handle(_ conn: NWConnection) {
        conn.start(queue: DispatchQueue(label: "zeekr.conn"))
        collect(conn, buffer: Data())
    }

    /// 收满「头 + Content-Length 指定的 body」再处理。
    /// 之前只 receive 一次：头/体分两个 TCP 段到达时 body 为空 → /api/call 解析出空方法名 → "unknown method"。
    private func collect(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else { conn.cancel(); return }
            var buf = buffer
            if let d = data { buf.append(d) }

            if let sep = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(data: buf[..<sep.lowerBound], encoding: .utf8) ?? ""
                let body = Data(buf[sep.upperBound...])
                let need = LocalServer.contentLength(head)
                if body.count >= need || isComplete || error != nil {
                    self.respond(conn, head: head, body: body)
                    return
                }
            }
            if isComplete || error != nil { conn.cancel(); return }
            self.collect(conn, buffer: buf)
        }
    }

    private func respond(_ conn: NWConnection, head: String, body: Data) {
        let line = head.components(separatedBy: "\r\n").first ?? ""
        let parts = line.components(separatedBy: " ")
        guard parts.count >= 2 else { conn.cancel(); return }
        var path = parts[1].components(separatedBy: "?").first ?? "/"
        path = path.removingPercentEncoding ?? path

        if path == "/api/call" {
            let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            let method = obj?["m"] as? String ?? ""
            let args = (obj?["a"] as? [Any]) ?? []
            let out: String
            if method.isEmpty {
                // 便于下次一眼定位：body 到底收到没有
                out = "{\"ok\":false,\"msg\":\"api/call body 为空 (\(body.count) 字节)\"}"
            } else {
                out = Bridge.shared.call(method, args.map { String(describing: $0) })
            }
            send(conn, status: "200 OK", mime: "text/plain; charset=utf-8", body: Data(out.utf8), noStore: true)
            return
        }

        if path == "/" { path = "/zeekr-app.html" }
        let fileURL = self.root.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        // 防目录穿越
        let safe = fileURL.standardizedFileURL.path.hasPrefix(self.root.standardizedFileURL.path)
        if !safe || !FileManager.default.fileExists(atPath: fileURL.path) {
            send(conn, status: "404 NOT FOUND", mime: "text/plain; charset=utf-8", body: Data("not found".utf8))
            return
        }
        let bodyData = (try? Data(contentsOf: fileURL)) ?? Data()
        send(conn, status: "200 OK", mime: LocalServer.mimeType(fileURL.pathExtension), body: bodyData)
    }

    private func send(_ conn: NWConnection, status: String, mime: String, body: Data, noStore: Bool = false) {
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: \(mime)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        if noStore { head += "Cache-Control: no-store\r\n" }
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }

    static func contentLength(_ head: String) -> Int {
        for l in head.components(separatedBy: "\r\n") {
            let p = l.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if p.count == 2,
               p[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                return Int(p[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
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
