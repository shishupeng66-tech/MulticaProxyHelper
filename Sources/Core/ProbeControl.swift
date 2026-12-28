import Foundation

public struct ProbeTarget: Equatable {
  public let url: URL
  public let server: Bool
}
public enum ProbePause: String, Equatable {
  case emptyTargets, invalidTarget, policyUnavailable
  public var message: String {
    switch self {
    case .emptyTargets:
      return "网络探测已暂停：未配置服务器或模型域名。本地代理与进程监测继续运行。"
    case .invalidTarget:
      return "网络探测已暂停：地址格式无效。请打开设置修正；本地监测继续运行。"
    case .policyUnavailable:
      return "网络探测已暂停：代理策略尚未确认。本地监测继续运行。"
    }
  }
}
public struct ProbeRun: Equatable {
  public let id: UInt64
  public let revision: UInt64
  public let targets: [ProbeTarget]
}
public enum ProbeDecision: Equatable {
  case disabled
  case paused(ProbePause)
  case waiting, cooldown
  case run(ProbeRun)
}

/// Pure, non-UI scheduler. Validation never presents a dialog or starts network I/O.
public struct ProbeScheduler {
  private var settings: Settings?
  private var revision: UInt64 = 0
  private var sequence: UInt64 = 0
  private var active: ProbeRun?
  public private(set) var paused: ProbePause?
  public private(set) var nextDue = Date.distantPast
  public init() {}

  public static func readiness(_ s: Settings, policyAvailable: Bool)
    -> Result<[ProbeTarget], ProbePauseError>
  {
    var targets: [ProbeTarget] = []
    for (value, server) in [(s.serverOrigin, true), (s.modelOrigin, false)] {
      let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
      if value.isEmpty { continue }
      guard let url = try? Policy.origin(value, server: server) else {
        return .failure(ProbePauseError(.invalidTarget))
      }
      targets.append(ProbeTarget(url: url, server: server))
    }
    guard !targets.isEmpty else { return .failure(ProbePauseError(.emptyTargets)) }
    guard policyAvailable else { return .failure(ProbePauseError(.policyUnavailable)) }
    return .success(targets)
  }
  private mutating func observe(_ s: Settings) {
    if settings != s {
      settings = s
      revision &+= 1
      nextDue = .distantPast
    }
  }
  public mutating func decide(
    settings s: Settings, policyAvailable: Bool, automatic: Bool, now: Date
  ) -> ProbeDecision {
    observe(s)
    if automatic && !s.networkProbes {
      paused = nil
      return .disabled
    }
    let targets: [ProbeTarget]
    switch Self.readiness(s, policyAvailable: policyAvailable) {
    case .failure(let error):
      paused = error.reason
      return .paused(error.reason)
    case .success(let result): targets = result
    }
    if paused != nil { nextDue = .distantPast }
    paused = nil
    if active != nil { return .waiting }
    if automatic && now < nextDue { return .cooldown }
    sequence &+= 1
    let run = ProbeRun(id: sequence, revision: revision, targets: targets)
    active = run
    // Arm before launching requests; a fast response/reentrant update cannot start another run.
    nextDue = now.addingTimeInterval(300)
    return .run(run)
  }
  public func isCurrent(_ run: ProbeRun, settings s: Settings) -> Bool {
    settings == s && active?.id == run.id && revision == run.revision
  }
  @discardableResult public mutating func finish(
    _ run: ProbeRun, settings s: Settings, failed: Bool, now: Date
  ) -> Bool {
    observe(s)
    guard active?.id == run.id else { return false }
    active = nil
    guard run.revision == revision else { return false }
    nextDue = now.addingTimeInterval(failed ? 900 : 300)
    return true
  }
}
public struct ProbePauseError: Error, Equatable {
  public let reason: ProbePause
  public init(_ reason: ProbePause) { self.reason = reason }
}

/// Stable conditions notify once; changed/recovered conditions remain pending through cooldown.
public struct NoticeLimiter {
  private var delivered: String?
  private var sentAt = Date.distantPast
  public let cooldown: TimeInterval
  public init(cooldown: TimeInterval = 300) { self.cooldown = cooldown }
  public mutating func shouldSend(_ signature: String, now: Date) -> Bool {
    guard !(delivered == nil && signature.isEmpty), signature != delivered else { return false }
    guard now.timeIntervalSince(sentAt) >= cooldown else { return false }
    delivered = signature
    sentAt = now
    return true
  }
}

public struct ServerCandidate: Equatable {
  public let origin: String
  public let source: String
  public init?(_ raw: String, source: String) {
    guard let u = try? Policy.origin(raw, server: true) else { return nil }
    var c = URLComponents(url: u, resolvingAgainstBaseURL: false)!
    c.path = ""
    self.origin = c.string!
    self.source = source
  }
}
public enum ServerDiscovery {
  public static func candidates(
    configured: String, environment: [String: String], daemonOrigins: [String]
  ) -> [ServerCandidate] {
    var result: [ServerCandidate] = []
    if let c = ServerCandidate(configured, source: "本机已保存设置") { result.append(c) }
    if let value = environment["MULTICA_SERVER_URL"],
      let c = ServerCandidate(value, source: "启动环境 MULTICA_SERVER_URL")
    {
      result.append(c)
    }
    for value in daemonOrigins {
      if let c = ServerCandidate(value, source: "当前用户 Daemon 参数／环境中的显式地址") {
        result.append(c)
      }
    }
    var seen = Set<String>()
    return result.filter { seen.insert($0.origin).inserted }
  }
}
