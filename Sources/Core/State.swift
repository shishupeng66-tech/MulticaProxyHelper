import Foundation

public enum Role: String { case app, daemon, runtime }
public struct ProcessInfoRecord {
  public var pid: Int32
  public var parent: Int32
  public var started: String
  public var path: String
  public var role: Role
  public var profile: String?
  public var proxy: [String: String]?
  public init(
    pid: Int32, parent: Int32, started: String, path: String, role: Role, profile: String? = nil,
    proxy: [String: String]?
  ) {
    self.pid = pid
    self.parent = parent
    self.started = started
    self.path = path
    self.role = role
    self.profile = profile
    self.proxy = proxy
  }
  public var identity: String { "\(pid):\(started):\(path)" }
}
public enum Match: String {
  case yes = "匹配"
  case no = "不匹配"
  case unknown = "无法读取"
}
public func matchEnvironment(_ p: ProcessInfoRecord, _ policy: Policy) -> Match {
  guard let e = p.proxy else { return .unknown }
  for k in Policy.keys {
    if k.lowercased() == "no_proxy" {
      let actual = Set(
        (e[k] ?? "").split(separator: ",").map {
          $0.trimmingCharacters(in: .whitespaces).lowercased()
        })
      if actual != Set(policy.bypass) { return .no }
    } else if (e[k] ?? "") != (policy.expected[k] ?? "") {
      return .no
    }
  }
  return .yes
}
public enum Fault: String, Codable {
  case proxyAppNotRunning, proxyUnavailable, proxyChanged, daemonMissing, environmentMismatch,
    environmentUnknown, serverUnreachable, modelNetworkUnreachable, modelAuthentication, modelQuota,
    insufficientEvidence, probePaused
}
public struct Finding: Equatable {
  public var code: Fault
  public var text: String
  public init(_ c: Fault, _ t: String) {
    code = c
    text = t
  }
}
public enum NetworkEvidence {
  case notTested
  case reachable(Date, Int)
  case failed(Date, Int)
}
public enum VerifiedProviderFault { case authentication, quota }
public struct Doctor {
  public static func diagnose(
    policy: Policy?, policyError: String?, processes: [ProcessInfoRecord], portReady: Bool?,
    proxyAppMissing: Bool, changed: Bool, server: NetworkEvidence, model: NetworkEvidence,
    verifiedProviderFault: VerifiedProviderFault? = nil
  ) -> [Finding] {
    var r: [Finding] = []
    if proxyAppMissing { r.append(Finding(.proxyAppNotRunning, "指定代理软件未运行；不能据此判断其他 VPN/TUN 状态。")) }
    if let warning = policy?.warning { r.append(Finding(.insufficientEvidence, warning)) }
    if let e = policyError { r.append(Finding(.insufficientEvidence, e)) }
    if portReady == false { r.append(Finding(.proxyUnavailable, "代理端口不可用；不会自动切换直连或重启任务。")) }
    if changed { r.append(Finding(.proxyChanged, "代理策略发生变化，请核对已有进程环境。")) }
    let ds = processes.filter { $0.role == .daemon }
    if ds.isEmpty { r.append(Finding(.daemonMissing, "未发现官方 Daemon。工具不会自动恢复或替换它。")) }
    if let policy = policy {
      if processes.contains(where: { matchEnvironment($0, policy) == .no }) {
        r.append(Finding(.environmentMismatch, "部分 Multica/Daemon/Runtime 代理环境不匹配；请查看诊断，勿在任务中重启。"))
      }
      if processes.contains(where: { matchEnvironment($0, policy) == .unknown }) {
        r.append(Finding(.environmentUnknown, "部分进程环境不可读取；状态未知，不推断为正常。"))
      }
    }
    if case .failed(_, let code) = server {
      r.append(
        [-999, -1012, -1013].contains(code)
          ? Finding(.insufficientEvidence, "探测取消或收到认证挑战，未发送凭据；不能确认业务状态。")
          : Finding(.serverUnreachable, "最近一次服务器探测失败；查看时间与错误码。"))
    }
    if case .failed(_, let code) = model {
      r.append(
        [-20001, -999, -1012, -1013].contains(code)
          ? Finding(.insufficientEvidence, "当前探测方式受限或收到认证挑战；未发送凭据，不能据此判断 Runtime 不可用。")
          : Finding(.modelNetworkUnreachable, "最近一次模型域名网络探测失败；不等于认证或额度异常。"))
    }
    if let f = verifiedProviderFault {
      r.append(
        f == .authentication
          ? Finding(.modelAuthentication, "已验证的模型服务错误：认证异常。")
          : Finding(.modelQuota, "已验证的模型服务错误：额度异常。"))
    }
    return r
  }
}
public enum LaunchDecision: Equatable {
  case start, reuse
  case blocked(String)
}
public struct Launcher {
  public static func preflight(policy: Policy?, processes: [ProcessInfoRecord], portReady: Bool?)
    -> LaunchDecision
  {
    guard let p = policy else { return .blocked("代理策略尚未确认。") }
    if p.proxies.isEmpty, p.warning != nil {
      return .blocked("自动模式未发现显式代理。请在设置中明确选择直接连接，或配置已确认的代理。")
    }
    if portReady == false { return .blocked("代理不可用，请先恢复代理。") }
    if processes.contains(where: { matchEnvironment($0, p) != .yes }) {
      return .blocked("已有进程环境不匹配或未知。需通过安全恢复检查；任务状态未知时不会重启。")
    }
    let apps = processes.filter { $0.role == .app }
    let ds = processes.filter { $0.role == .daemon }
    if apps.count > 1 || ds.count > 1 { return .blocked("发现多个实例，需要人工确认目标。") }
    return apps.isEmpty ? .start : .reuse
  }
  public static func confirmed(_ policy: Policy, processes: [ProcessInfoRecord]) -> Bool {
    processes.contains { $0.role == .app } && processes.contains { $0.role == .daemon }
      && processes.allSatisfy { matchEnvironment($0, policy) == .yes }
  }
  public static func openArguments(app: String, policy: Policy) -> [String] {
    var a = ["-a", app]
    for k in Policy.keys { a += ["--env", policy.expected[k].map { "\(k)=\($0)" } ?? k] }
    return a
  }
}
public struct ReplacementTracker {
  private var previous = Set<String>()
  private var initialized = false
  public init() {}
  public mutating func update(_ ps: [ProcessInfoRecord]) -> Bool {
    let next = Set(ps.filter { $0.role == .daemon }.map(\.identity))
    defer {
      previous = next
      initialized = true
    }
    return initialized && next != previous
  }
}
public struct MetadataEvent: Equatable {
  public var status: String
  public var observed: Date
  public static func parseData(_ data: Data, now: Date) -> MetadataEvent? {
    guard data.count < 4096 else { return nil }
    // Byte-gate the static diagnostic header before decoding any field value.
    // Non-diagnostic output is discarded without UTF-8 conversion.
    let raw = Array(data.prefix(160))
    var clean = [UInt8]()
    var index = 0
    while index < raw.count {
      if raw[index] == 27, index + 1 < raw.count, raw[index + 1] == 91 {
        index += 2
        while index < raw.count && !(64...126).contains(Int(raw[index])) { index += 1 }
        if index < raw.count { index += 1 }
        continue
      }
      clean.append(raw[index])
      index += 1
    }
    let header = Data(clean)
    guard let marker = header.range(of: Data(" INF task completed ".utf8)), marker.lowerBound >= 8
    else { return nil }
    let timestamp = header[..<marker.lowerBound]
    guard timestamp.allSatisfy({ (48...57).contains($0) || $0 == 58 || $0 == 46 }) else {
      return nil
    }
    for status in ["completed", "failed", "cancelled"] {
      let token = Data((" status=" + status).utf8)
      if let range = data.range(of: token) {
        let end = range.upperBound
        if end == data.endIndex || [UInt8(32), 13, 27].contains(data[end]) {
          return MetadataEvent(status: status, observed: now)
        }
      }
    }
    return nil
  }
  public static func parse(_ input: String, now: Date) -> MetadataEvent? {
    parseData(Data(input.utf8), now: now)
  }
}
public struct InstallerRules {
  public static func validate(
    sourceID: String?, targetID: String?, targetExists: Bool, running: Bool, expected: String
  ) throws {
    if running { throw HelperError.invalid("请先退出 Proxy Helper 自身。无需退出 Multica 或 Daemon。") }
    guard sourceID == expected, !targetExists || targetID == expected else {
      throw HelperError.invalid("安装目标或来源身份不符，已停止。")
    }
  }
}

public func proxySoftwareLabel(path: String) -> String {
  if let range = path.range(of: ".app/") {
    return URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".app").deletingPathExtension()
      .lastPathComponent
  }
  return URL(fileURLWithPath: path).lastPathComponent + "（监听进程）"
}
