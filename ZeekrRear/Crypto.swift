import Foundation
import CommonCrypto

/// 极氪网关签名/加密原语（与 Android Crypto.java 逐条对应）
enum Crypto {

    static func b64(_ raw: Data) -> String { raw.base64EncodedString() }

    static func md5B64(_ body: String) -> String {
        let d = Data((body).utf8)
        var out = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        _ = d.withUnsafeBytes { CC_MD5($0.baseAddress, CC_LONG(d.count), &out) }
        return b64(Data(out))
    }

    static func sha1Hex(_ text: String) -> String {
        let d = Data(text.utf8)
        var out = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        _ = d.withUnsafeBytes { CC_SHA1($0.baseAddress, CC_LONG(d.count), &out) }
        return out.map { String(format: "%02x", $0) }.joined()
    }

    static func hmacB64(algo: CCHmacAlgorithm, key: String, text: String) -> String {
        let keyD = Data(key.utf8), textD = Data(text.utf8)
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        keyD.withUnsafeBytes { k in
            textD.withUnsafeBytes { t in
                CCHmac(algo, k.baseAddress, keyD.count, t.baseAddress, textD.count, &out)
            }
        }
        let len = (algo == CCAlgorithm(kCCHmacAlgSHA1)) ? Int(CC_SHA1_DIGEST_LENGTH) : Int(CC_SHA256_DIGEST_LENGTH)
        return b64(Data(out.prefix(len)))
    }

    /// GW1: sha1(join(sorted([ts, nonce, CA_SECRET])))
    static func signGw1(_ ts: String, _ nonce: Int64, _ caSecret: String) -> String {
        let parts = [ts, String(nonce), caSecret].sorted()
        return sha1Hex(parts.joined())
    }

    /// GW2: HMAC-SHA1 over the multi-line canonical string, base64
    static func signGw2(_ method: String, _ path: String, _ params: [String: String]?,
                        _ body: String?, _ ts: String, _ nonce: String, _ lineSecret: String) -> String {
        let bodyB64 = md5B64(body ?? "")
        var qs = ""
        if let params = params {
            for k in params.keys.sorted() {
                if !qs.isEmpty { qs += "&" }
                qs += k + "=" + (params[k] ?? "")
            }
        }
        let signing = "application/json;responseformat=3\n"
            + "x-api-signature-nonce:" + nonce + "\n"
            + "x-api-signature-version:1.0\n"
            + "\n"
            + qs + "\n"
            + bodyB64 + "\n"
            + ts + "\n"
            + method.uppercased() + "\n"
            + path
        return hmacB64(algo: CCHmacAlgorithm(kCCHmacAlgSHA1), key: lineSecret, text: signing)
    }

    /// GW3: HMAC-SHA256(canonical) → base64
    static let gw3Signed: Set<String> = [
        "x-app-id", "content-type", "x-api-signature-nonce",
        "x-timestamp", "x-api-signature-version", "x-project-id", "authorization",
        "accept-language", "x-vin", "x-device-id", "x-platform"
    ]

    static func gw3Query(_ params: [String: String]?) -> String {
        guard let params = params, !params.isEmpty else { return "" }
        var sb = ""
        for k in params.keys.sorted() {
            if !sb.isEmpty { sb += "&" }
            var v = params[k] ?? ""
            v = v.replacingOccurrences(of: "*", with: "%2A")
                 .replacingOccurrences(of: "%2F", with: "/")
                 .replacingOccurrences(of: "%3F", with: "?")
            sb += k + "=" + v
        }
        return sb
    }

    static func signGw3(_ method: String, _ path: String, _ headers: [String: String],
                        _ params: [String: String]?, _ body: String?, _ sncSecret: String) -> String {
        var head = ""
        for name in headers.keys.sorted(by: { $0.lowercased() < $1.lowercased() }) {
            let lower = name.lowercased()
            guard gw3Signed.contains(lower) else { continue }
            let value = headers[name]
            if (lower == "x-vin" || lower == "authorization"), (value ?? "").isEmpty { continue }
            head += lower + ":" + (value ?? "") + "\n"
        }
        let query = gw3Query(params)
        let queryPart = query.isEmpty ? "" : query + "\n"

        var ctype = ""
        for (n, v) in headers where n.lowercased() == "content-type" {
            ctype = v.lowercased()
        }
        var bodyPart = ""
        if let body = body, ctype.contains("application/json") {
            bodyPart = md5B64(body) + "\n"
        }
        let canonical = head + queryPart + bodyPart + method.uppercased() + "\n" + path
        return hmacB64(algo: CCHmacAlgorithm(kCCHmacAlgSHA256), key: sncSecret, text: canonical)
    }

    /// VIN 加密 AES-128-CBC + PKCS7
    static func encryptVin(_ vin: String, _ key: String, _ iv: String) -> String {
        let data = Data(vin.utf8), keyD = Data(key.utf8), ivD = Data(iv.utf8)
        let outLen = data.count + kCCBlockSizeAES128
        var out = Data(count: outLen)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outP in
            data.withUnsafeBytes { dataP in
                keyD.withUnsafeBytes { keyP in
                    ivD.withUnsafeBytes { ivP in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES128),
                                CCOptions(kCCOptionPKCS7Padding),
                                keyP.baseAddress, keyD.count, ivP.baseAddress,
                                dataP.baseAddress, data.count,
                                outP.baseAddress, outLen, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return "" }
        return b64(out.prefix(moved))
    }
}
