import Foundation

/// 把车况 JSON 拍平成「路径 → 值」再按别名查找（对应 Android Flatten.java）
final class Flatten {

    private var byPath: [(String, Any?)] = []

    init(_ root: Any?) { collect("", root) }

    private func collect(_ prefix: String, _ node: Any?) {
        guard let node = node, !(node is NSNull) else {
            if !prefix.isEmpty { byPath.append((prefix, nil)) }
            return
        }
        if let o = node as? [String: Any] {
            for k in o.keys {
                let child = prefix.isEmpty ? k.lowercased() : prefix + "." + k.lowercased()
                collect(child, o[k])
            }
        } else if let a = node as? [Any] {
            for (i, v) in a.enumerated() {
                collect(prefix + "[\(i)]", v)
            }
        } else {
            byPath.append((prefix, node))
        }
    }

    /// 按别名表取第一个命中的值；带点的别名按完整路径（允许后缀）匹配。
    func pick(_ aliases: [String]) -> Any? {
        for alias in aliases {
            let a = alias.lowercased()
            if a.contains(".") {
                for (k, v) in byPath where k == a { return v }
                for (k, v) in byPath where k.hasSuffix("." + a) { return v }
            } else {
                for (k, v) in byPath {
                    let leaf = k.components(separatedBy: ".").last ?? k
                    if leaf == a { return v }
                }
            }
        }
        return nil
    }

    /// 位置相关字段：路径同时含 base 与位置别名即命中（分层/拼接两种命名都认）
    func perPosition(_ bases: [String], _ posAliases: [String]) -> Any? {
        for (path, v) in byPath {
            let seg = path.components(separatedBy: ".").filter { !$0.isEmpty }
            let leaf = seg.last ?? path
            for base in bases {
                let b = base.lowercased()
                for pos in posAliases {
                    let p = pos.lowercased()
                    if seg.contains(b) && seg.contains(p) { return v }
                    if leaf.hasPrefix(b) && leaf.hasSuffix(p) && leaf.count > b.count { return v }
                }
            }
        }
        return nil
    }

    func dumpPaths() -> String {
        byPath.map { "\($0.0)=\($0.1 ?? "null")" }.joined(separator: "\n")
    }

    /// 兜底：按路径片段猜字段，值需落在 [min,max]
    func fuzzy(_ pathNeed: [String], _ leafNeed: [String], _ leafAvoid: [String],
               _ min: Double, _ max: Double) -> Any? {
        for (path, v) in byPath {
            let leaf = path.components(separatedBy: ".").last ?? path
            var ok = true
            for n in pathNeed where !path.contains(n) { ok = false; break }
            if !ok { continue }
            ok = leafNeed.isEmpty
            for n in leafNeed where leaf.contains(n) { ok = true; break }
            if !ok { continue }
            for n in leafAvoid where leaf.contains(n) { ok = false; break }
            if !ok { continue }
            guard let d = Flatten.asDouble(v) else { continue }
            let a = abs(d)
            if a < min || a > max { continue }
            return v
        }
        return nil
    }

    // ---- 类型转换 ----

    static func asDouble(_ v: Any?) -> Double? {
        guard let v = v, !(v is NSNull) else { return nil }
        if let n = v as? NSNumber { return n.doubleValue }
        if let b = v as? Bool { return b ? 1 : 0 }
        let s = String(describing: v).trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }
        return Double(s)
    }

    static func asInt(_ v: Any?) -> Int? {
        guard let d = asDouble(v) else { return nil }
        return Int(d.rounded())
    }

    static func asBool(_ v: Any?) -> Bool? {
        guard let v = v, !(v is NSNull) else { return nil }
        if let b = v as? Bool { return b }
        if let d = asDouble(v) { return d != 0 }
        let s = String(describing: v).trimmingCharacters(in: .whitespaces).lowercased()
        if s.isEmpty { return nil }
        return ["true", "open", "1", "on", "opened", "unlocked"].contains(s)
    }
}
