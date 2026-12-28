import Foundation

public enum ProxyMode: String, Codable, CaseIterable { case auto, manual, direct }
public struct Settings: Codable, Equatable {
  public var schema = 1
  public var mode: ProxyMode = .auto
  public var httpProxy = ""
  public var httpsProxy = ""
  public var socksProxy = ""
  public var requireProxy = false
  public var extraBypass = ""
  public var multicaPath = ""
  public var serverOrigin = ""
  public var modelOrigin = ""
  public var preferredProxyApp = ""
  public var taskMetadata = false
  public var notifications = true
  public var networkProbes = false
  public init() {}
}
public enum HelperError: Error, LocalizedError, Equatable {
  case invalid(String)
  public var errorDescription: String? {
    if case .invalid(let s) = self { return s }
    return nil
  }
}
public struct ProxyEndpoint: Equatable, Codable {
  public let scheme: String
  public let host: String
  public let port: Int
  public var url: String { "\(scheme)://\(host.contains(":") ? "[\(host)]" : host):\(port)" }
  public init(_ value: String) throws {
    guard let u = URLComponents(string: value), let s = u.scheme?.lowercased(),
      ["http", "https", "socks5", "socks5h"].contains(s), let h = u.host, !h.isEmpty,
      let p = u.port, (1...65535).contains(p), u.user == nil, u.password == nil, u.query == nil,
      u.fragment == nil, u.path.isEmpty || u.path == "/"
    else { throw HelperError.invalid("代理格式错误；仅支持无账号口令的 http/https/socks5/socks5h 地址和端口。") }
    scheme = s
    host = h.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    port = p
  }
}
public struct SystemProxy {
  public var http: String?
  public var https: String?
  public var socks: String?
  public var pac: Bool
  public init(http: String? = nil, https: String? = nil, socks: String? = nil, pac: Bool = false) {
    self.http = http
    self.https = https
    self.socks = socks
    self.pac = pac
  }
}
public struct Policy: Equatable {
  public static let keys = [
    "http_proxy", "https_proxy", "all_proxy", "no_proxy", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
    "NO_PROXY",
  ]
  public static let defaults = [
    "localhost", "127.0.0.1", "::1", ".local", ".ts.net", "10.0.0.0/8", "172.16.0.0/12",
    "192.168.0.0/16", "100.64.0.0/10", "169.254.0.0/16",
  ]
  public var proxies: [String: ProxyEndpoint]
  public var bypass: [String]
  public var source: String
  public var warning: String?
  public var expected: [String: String] {
    var r = ["no_proxy": bypass.joined(separator: ","), "NO_PROXY": bypass.joined(separator: ",")]
    for (k, v) in proxies {
      r[k] = v.url
      r[k.uppercased()] = v.url
    }
    return r
  }
  public func environment(_ inherited: [String: String]) -> [String: String] {
    var e = inherited
    for k in Self.keys { e.removeValue(forKey: k) }
    e.merge(expected) { _, n in n }
    return e
  }
  public static func make(_ settings: Settings, system: SystemProxy, inherited: [String: String])
    throws -> Policy
  {
    var raw: [String: String] = [:]
    var source = "直接连接"
    var warning: String?
    switch settings.mode {
    case .direct: source = "用户选择直接连接"
    case .manual:
      source = "手动配置"
      for (k, v) in [
        ("http_proxy", settings.httpProxy), ("https_proxy", settings.httpsProxy),
        ("all_proxy", settings.socksProxy),
      ] where !v.trimmingCharacters(in: .whitespaces).isEmpty {
        raw[k] = v.trimmingCharacters(in: .whitespaces)
      }
      if raw.isEmpty { throw HelperError.invalid("手动模式至少填写一个代理地址；无需代理请选择直接连接。") }
    case .auto:
      // Native system settings take precedence over potentially stale GUI launch environment.
      for (k, v) in [
        ("http_proxy", system.http), ("https_proxy", system.https), ("all_proxy", system.socks),
      ] { if let v = v { raw[k] = v } }
      if !raw.isEmpty {
        source = "系统代理"
      } else if system.pac {
        throw HelperError.invalid("检测到 PAC/自动代理；MVP 不执行 PAC。请手动填写已确认的代理或明确选择直接连接。")
      } else {
        for k in ["http_proxy", "https_proxy", "all_proxy"] {
          if let v = inherited[k] ?? inherited[k.uppercased()], !v.isEmpty { raw[k] = v }
        }
        source = raw.isEmpty ? "未发现代理（系统未配置）" : "启动环境（系统无显式代理）"
        if raw.isEmpty { warning = "未发现显式代理；TUN/VPN 出口状态未知。需要代理时请启用“必须使用代理”。" }
      }
    }
    if settings.requireProxy && settings.mode != .direct && raw.isEmpty {
      throw HelperError.invalid("必须使用代理，但当前未发现代理；请检查代理软件或手动配置。")
    }
    if raw["https_proxy"] == nil { raw["https_proxy"] = raw["http_proxy"] }
    var parsed: [String: ProxyEndpoint] = [:]
    for (k, v) in raw { parsed[k] = try ProxyEndpoint(v) }
    var rules = defaults
    for key in ["no_proxy", "NO_PROXY"] {
      rules += (inherited[key] ?? "").split(separator: ",").map(String.init)
    }
    rules += settings.extraBypass.split(separator: ",").map(String.init)
    if !settings.serverOrigin.isEmpty {
      rules.append(
        try origin(settings.serverOrigin, server: true).host!.trimmingCharacters(
          in: CharacterSet(charactersIn: "[]")))
    }
    var seen = Set<String>()
    rules = rules.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter {
      !$0.isEmpty && seen.insert($0).inserted
    }
    guard
      rules.allSatisfy({
        $0.rangeOfCharacter(from: .controlCharacters) == nil && !$0.contains(" ")
          && !$0.contains("@")
      })
    else { throw HelperError.invalid("绕过规则含有无效字符。请用逗号分隔主机、域名后缀或网段。") }
    return Policy(proxies: parsed, bypass: rules, source: source, warning: warning)
  }
  public func shouldBypass(_ hostname: String) -> Bool {
    let host = hostname.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    func ip(_ s: String) -> UInt32? {
      let a = s.split(separator: ".")
      guard a.count == 4 else { return nil }
      var n: UInt32 = 0
      for x in a {
        guard let v = UInt32(x), v < 256 else { return nil }
        n = (n << 8) | v
      }
      return n
    }
    return bypass.contains { rule in
      if rule == "*" || rule == host { return true }
      if rule.hasPrefix(".") {
        let suffix = String(rule.dropFirst())
        return host == suffix || host.hasSuffix("." + suffix)
      }
      let bits = rule.split(separator: "/")
      if bits.count == 2, let width = Int(bits[1]), (0...32).contains(width), let a = ip(host),
        let b = ip(String(bits[0]))
      {
        let mask: UInt32 = width == 0 ? 0 : UInt32.max << (32 - width)
        return a & mask == b & mask
      }
      return false
    }
  }
  public static func origin(_ value: String, server: Bool) throws -> URL {
    guard let c = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
      let scheme = c.scheme?.lowercased(), scheme == "https" || (server && scheme == "http"),
      let host = c.host, !host.isEmpty, c.user == nil, c.password == nil, c.query == nil,
      c.fragment == nil, c.path.isEmpty || c.path == "/"
    else {
      throw HelperError.invalid(
        server ? "服务器请填写 http(s)://主机:端口，不含账号、路径或参数。" : "模型探测请填写 https://主机:端口，不含账号、路径或参数。")
    }
    if let p = c.port, !(1...65535).contains(p) { throw HelperError.invalid("端口范围错误。") }
    guard let u = c.url else { throw HelperError.invalid("地址无效。") }
    return u
  }
}
