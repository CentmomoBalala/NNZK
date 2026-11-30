import Foundation

/// 极简 HTTPS 客户端（同步语义，内部信号量等待；与 Android Http.java 对应）
enum Http {

    static func request(_ method: String, _ url: String, _ headers: [String: String]?,
                        _ body: String?, _ timeoutMs: Int) throws -> String {
        guard let u = URL(string: url) else { throw NSError(domain: "http", code: -1,
            userInfo: [NSLocalizedDescriptionKey: "bad url"]) }
        var req = URLRequest(url: u, timeoutInterval: Double(timeoutMs) / 1000.0)
        req.httpMethod = method
        if let headers = headers {
            for (k, v) in headers where k != "" {
                req.setValue(v, forHTTPHeaderField: k)   // 空值也要发（对齐 Java）
            }
        }
        if let body = body {
            req.httpBody = Data(body.utf8)
        }
        var result: Result<String, Error>!
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let err = err { result = .failure(err); sem.signal(); return }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            if code < 200 || code >= 300 {
                result = .failure(NSError(domain: "http", code: code,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(code) \(trim(text))"]))
            } else {
                result = .success(text)
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + .milliseconds(timeoutMs + 3000))
        if result == nil {
            throw NSError(domain: "http", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "timeout"])
        }
        switch result! {
        case .success(let s): return s
        case .failure(let e): throw e
        }
    }

    static func trim(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.count > 300 ? String(t.prefix(300)) + "…" : t
    }
}
