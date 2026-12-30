import Foundation
import SystemConfiguration

/// Only the fallback needed by a client using this PAC. Never writes proxy preferences.
struct SystemPath: Equatable {
    let http: String
    let https: String
    let exceptions: [String]
    let simpleNames: Bool

    static func current(port: UInt16) throws -> SystemPath {
        guard let values = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            throw Problem("无法读取系统代理，请检查网络设置。")
        }
        return try SystemPath(values: values, port: port)
    }

    init(values: [String: Any], port: UInt16) throws {
        func on(_ key: String) -> Bool { (values[key] as? NSNumber)?.boolValue == true }
        let ownPAC = "http://127.0.0.1:\(port)/routepin.pac"
        guard !on("ProxyAutoDiscoveryEnable"),
              !on("ProxyAutoConfigEnable") || values["ProxyAutoConfigURLString"] as? String == ownPAC else {
            throw Problem("系统正在使用其他 PAC 或自动发现，无法安全合并。可单独使用本地 HTTP 代理。")
        }
        func proxy(_ scheme: String) throws -> String? {
            guard on(scheme + "Enable") else { return nil }
            guard let host = values[scheme + "Proxy"] as? String, Endpoint.validHost(host) || host == "::1",
                  let number = values[scheme + "Port"] as? NSNumber, let value = UInt16(exactly: number.intValue),
                  value > 0, !isLoopback(host) || value != port else {
                throw Problem("系统代理地址无效或与本地端口冲突，请检查 \(scheme) 设置。")
            }
            let kind = scheme == "SOCKS" ? "SOCKS5" : "PROXY"
            return "\(kind) \(host == "::1" ? "[::1]" : host):\(value)"
        }

        let other = try proxy("SOCKS") ?? "DIRECT"
        http = try proxy("HTTP") ?? other
        https = try proxy("HTTPS") ?? other
        exceptions = (values["ExceptionsList"] as? [String] ?? []).map { $0.lowercased() }
        simpleNames = on("ExcludeSimpleHostnames")
    }

    var summary: String {
        if http == "DIRECT", https == "DIRECT" { return "直连" }
        if http == https { return http.replacingOccurrences(of: "PROXY ", with: "") }
        return "按系统协议设置"
    }
}

struct AutoConfig {
    let routes: [Route]
    let port: UInt16

    /// No DNS lookups, upstream credentials, or upstream names in the generated script.
    func script(fallback: SystemPath) throws -> String {
        let ranges = routes.map { [$0.network.base, $0.network.base | ~$0.network.mask] }
        func json<T: Encodable>(_ object: T) throws -> String {
            String(decoding: try JSONEncoder().encode(object), as: UTF8.self)
                .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        }
        return """
        function rpIP(h) {
          var p = h.split("."), n = 0;
          if (p.length !== 4) return -1;
          for (var i = 0; i < 4; i++) {
            if (!/^(0|[1-9][0-9]{0,2})$/.test(p[i]) || +p[i] > 255) return -1;
            n = n * 256 + (+p[i]);
          }
          return n;
        }
        function FindProxyForURL(url, host) {
          host = host.toLowerCase();
          var n = rpIP(host), ranges = \(try json(ranges)), i;
          for (i = 0; i < ranges.length; i++) {
            if (n >= ranges[i][0] && n <= ranges[i][1]) return "PROXY 127.0.0.1:\(port)";
          }
          if (host === "localhost" || host === "::1" || host === "[::1]" ||
              (n >= 2130706432 && n <= 2147483647)) return "DIRECT";
          if (\(fallback.simpleNames) && isPlainHostName(host)) return "DIRECT";
          var skip = \(try json(fallback.exceptions));
          for (i = 0; i < skip.length; i++) {
            var rule = skip[i], parts = rule.split("/");
            if (parts.length === 2 && n >= 0 && rpIP(parts[0]) >= 0 && /^[0-9]+$/.test(parts[1]) && +parts[1] <= 32) {
              var width = Math.pow(2, 32 - (+parts[1]));
              if (Math.floor(n / width) === Math.floor(rpIP(parts[0]) / width)) return "DIRECT";
            } else if (shExpMatch(host, rule) || (rule[0] === "." && dnsDomainIs(host, rule)) ||
                       (rule === "<local>" && isPlainHostName(host))) return "DIRECT";
          }
          return /^(https|wss):/i.test(url) ? \(try json(fallback.https)) : \(try json(fallback.http));
        }
        """
    }
}
