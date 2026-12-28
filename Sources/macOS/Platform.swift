#if os(macOS)
  import AppKit
  import Foundation
  import SystemConfiguration
  import Network
  import Darwin
  import CryptoKit
  #if SWIFT_PACKAGE
    import MPHCore
  #endif

  let helperID = "org.multicaproxyhelper.mac"
  let helperName = "Multica Proxy Helper"
  let helperVersion = "0.1.0"
  let supportRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/MulticaProxyHelper", isDirectory: true)

  struct CommandResult {
    let code: Int32
    let output: String
  }
  func command(
    _ path: String, _ args: [String], environment: [String: String]? = nil,
    timeout: TimeInterval = 5
  ) -> CommandResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.environment = environment
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    var bytes = Data()
    let lock = NSLock()
    let group = DispatchGroup()
    do { try p.run() } catch { return CommandResult(code: -1, output: "") }
    group.enter()
    DispatchQueue.global(qos: .utility).async {
      while true {
        let chunk = pipe.fileHandleForReading.availableData
        if chunk.isEmpty { break }
        lock.lock()
        if bytes.count < 2_000_000 { bytes.append(chunk.prefix(2_000_000 - bytes.count)) }
        lock.unlock()
      }
      group.leave()
    }
    let until = Date().addingTimeInterval(timeout)
    while p.isRunning && Date() < until { Thread.sleep(forTimeInterval: 0.02) }
    if p.isRunning {
      p.terminate()
      Thread.sleep(forTimeInterval: 0.1)
      if p.isRunning { Darwin.kill(p.processIdentifier, SIGKILL) }
    }
    p.waitUntilExit()
    _ = group.wait(timeout: .now() + 2)
    lock.lock()
    let text = String(decoding: bytes, as: UTF8.self)
    lock.unlock()
    return CommandResult(code: p.terminationStatus, output: text)
  }
  func digest(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
  }
  final class Store {
    let root: URL
    private let logLock = NSLock()
    private(set) var loadWarning: String?
    init(root: URL = supportRoot) { self.root = root }
    func load() -> Settings {
      let u = root.appendingPathComponent("settings.json")
      guard FileManager.default.fileExists(atPath: u.path) else { return Settings() }
      guard let d = try? Data(contentsOf: u),
        let s = try? JSONDecoder().decode(Settings.self, from: d), s.schema == 1
      else {
        loadWarning = "设置文件不可读或版本不支持；高级设置仍可打开，不会创建新 Multica 进程或发起探测。"
        return Settings()
      }
      loadWarning = nil
      return s
    }
    func save(_ s: Settings) throws {
      try FileManager.default.createDirectory(
        at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let u = root.appendingPathComponent("settings.json")
      try JSONEncoder().encode(s).write(to: u, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
    }
    // Closed vocabulary only: never accepts URLs, error payloads or environment values.
    func log(_ event: LogEvent) {
      logLock.lock()
      defer { logLock.unlock() }
      let fm = FileManager.default
      let dir = root.appendingPathComponent("Diagnostics")
      try? fm.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let day = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
      let file = dir.appendingPathComponent(day + ".jsonl")
      if ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 262144 {
        let line =
          "{\"time\":\"\(ISO8601DateFormatter().string(from:Date()))\",\"event\":\"\(event.rawValue)\"}\n"
        if !fm.fileExists(atPath: file.path) {
          fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        if let f = try? FileHandle(forWritingTo: file) {
          _ = try? f.seekToEnd()
          try? f.write(contentsOf: Data(line.utf8))
          try? f.close()
        }
      }
      for u
        in (try? fm.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
      where u.pathExtension == "jsonl" {
        if let t = try? u.resourceValues(forKeys: [.contentModificationDateKey])
          .contentModificationDate, Date().timeIntervalSince(t) > 7 * 86400
        {
          try? fm.removeItem(at: u)
        }
      }
    }
  }
  enum LogEvent: String {
    case started, stopped, checked, policyChanged, daemonReplaced, findingChanged, probeCompleted,
      launchRequested, launchConfirmed, launchUnconfirmed, settingsSaved
  }
  struct ProcSample {
    var pid: Int32
    var parent: Int32
    var started: String
    var path: String
  }
  struct ProcessArguments {
    var args: [String]
    var daemonStart: Bool
    var serverOrigin: String?
    var proxy: [String: String]?
  }
  func selectedArguments(_ pid: Int32) -> ProcessArguments? {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4, size < 4_000_000 else { return nil }
    var b = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &b, &size, nil, 0) == 0 else { return nil }
    let argc = b.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
    guard argc >= 0, argc < 10000 else { return nil }
    var i = 4
    func string() -> String? {
      guard i < size else { return nil }
      let start = i
      while i < size && b[i] != 0 { i += 1 }
      guard i < size else { return nil }
      let s = String(bytes: b[start..<i], encoding: .utf8)
      i += 1
      return s
    }
    guard string() != nil else { return nil }
    while i < size && b[i] == 0 { i += 1 }
    var args: [String] = []
    var awaitingProfile = false
    var awaitingServer = false
    var serverOrigin: String?
    var commandWords: [String] = []
    for index in 0..<argc {
      guard i < size else { return nil }
      let start = i
      while i < size && b[i] != 0 { i += 1 }
      guard i < size else { return nil }
      let slice = b[start..<i]
      i += 1
      if index == 0 { continue }
      if !awaitingProfile && !awaitingServer && slice.first != 45 && commandWords.count < 2 {
        if slice.elementsEqual("daemon".utf8) { commandWords.append("daemon") }
        else if slice.elementsEqual("start".utf8) { commandWords.append("start") }
        else { commandWords.append("other") }
      }
      // Only retain validated server origins; never credentials, paths or query parameters.
      if awaitingServer {
        if !slice.contains(64), !slice.contains(63),
          let candidate = ServerCandidate(
            String(decoding: slice, as: UTF8.self), source: "argument")
        {
          serverOrigin = candidate.origin
        }
        awaitingServer = false
        continue
      }
      if slice.elementsEqual("--server-url".utf8) {
        awaitingServer = true
        continue
      }
      if slice.starts(with: Array("--server-url=".utf8)) {
        let value = slice.dropFirst("--server-url=".utf8.count)
        if !value.contains(64), !value.contains(63),
          let candidate = ServerCandidate(
            String(decoding: value, as: UTF8.self), source: "argument")
        {
          serverOrigin = candidate.origin
        }
        continue
      }
      if slice.starts(with: Array("--profile=".utf8)) {
        let value = String(decoding: slice.dropFirst("--profile=".utf8.count), as: UTF8.self)
        if value.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil {
          args.append(contentsOf: ["--profile", value])
        }
        continue
      }
      // Never retain arbitrary command arguments (which could include credentials).
      if awaitingProfile {
        if let value = String(bytes: slice, encoding: .utf8),
          value.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
        {
          args.append(value)
        }
        awaitingProfile = false
        continue
      }
      for flag in ["daemon", "start", "--foreground", "--profile"]
      where slice.elementsEqual(flag.utf8) {
        args.append(flag)
        if flag == "--profile" { awaitingProfile = true }
        break
      }
    }
    var proxy: [String: String] = [:]
    var environmentVisible = false
    while i < size {
      let start = i
      while i < size && b[i] != 0 { i += 1 }
      let end = i
      i += 1
      if end == start { continue }
      guard let eq = b[start..<end].firstIndex(of: 61) else { continue }
      environmentVisible = true
      guard let key = String(bytes: b[start..<eq], encoding: .utf8) else { continue }
      let valueBytes = b[(eq + 1)..<end]
      if key == "MULTICA_SERVER_URL" {
        if serverOrigin == nil, !valueBytes.contains(64), !valueBytes.contains(63),
          let candidate = ServerCandidate(
            String(decoding: valueBytes, as: UTF8.self), source: "environment")
        {
          serverOrigin = candidate.origin
        }
        continue
      }
      guard Policy.keys.contains(key) else { continue }
      if valueBytes.contains(64) {
        proxy[key] = "[credential-bearing proxy omitted]"
        continue
      }
      if valueBytes.count > 8192 {
        proxy[key] = "[oversized value omitted]"
        continue
      }
      if key.lowercased() == "no_proxy" {
        proxy[key] = String(decoding: valueBytes, as: UTF8.self)
      } else if let endpoint = try? ProxyEndpoint(String(decoding: valueBytes, as: UTF8.self)) {
        proxy[key] = endpoint.url
      } else {
        proxy[key] = "[invalid proxy value omitted]"
      }
    }
    return ProcessArguments(
      args: args, daemonStart: commandWords == ["daemon", "start"], serverOrigin: serverOrigin,
      proxy: environmentVisible ? proxy : nil)
  }
  func systemProxy() -> SystemProxy {
    let d = (SCDynamicStoreCopyProxies(nil) as? [String: Any]) ?? [:]
    func field(_ prefix: String, _ scheme: String) -> String? {
      guard (d[prefix + "Enable"] as? NSNumber)?.intValue == 1,
        let host = d[prefix + "Proxy"] as? String, let port = d[prefix + "Port"] as? NSNumber
      else { return nil }
      return "\(scheme)://\(host.contains(":") ? "[\(host)]" : host):\(port)"
    }
    return SystemProxy(
      http: field("HTTP", "http"), https: field("HTTPS", "http"), socks: field("SOCKS", "socks5"),
      pac: (d["ProxyAutoConfigEnable"] as? NSNumber)?.boolValue == true
        || (d["ProxyAutoDiscoveryEnable"] as? NSNumber)?.boolValue == true)
  }
  func discoverMultica(_ settings: Settings) -> URL? {
    var candidates: [URL] = []
    if !settings.multicaPath.isEmpty {
      candidates.append(URL(fileURLWithPath: settings.multicaPath))
    }
    if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "ai.multica.desktop") {
      candidates.append(u)
    }
    candidates += [
      URL(fileURLWithPath: "/Applications/Multica.app"),
      FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Applications/Multica.app"),
    ]
    return candidates.first { Bundle(url: $0)?.bundleIdentifier == "ai.multica.desktop" }
  }
  func samples() -> [ProcSample] {
    let r = command("/bin/ps", ["-U", String(getuid()), "-o", "pid=,ppid=,lstart=,comm="])
    guard r.code == 0,
      let exp = try? NSRegularExpression(pattern: #"^\s*(\d+)\s+(\d+)\s+(.{24})\s+(.*)$"#)
    else { return [] }
    return r.output.split(separator: "\n").compactMap { sub in
      let s = String(sub)
      guard let m = exp.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else {
        return nil
      }
      func g(_ i: Int) -> String { String(s[Range(m.range(at: i), in: s)!]) }
      guard let pid = Int32(g(1)), let parent = Int32(g(2)) else { return nil }
      return ProcSample(pid: pid, parent: parent, started: g(3), path: g(4))
    }
  }
  func inspect(_ app: URL?, _ all: [ProcSample]) -> [ProcessInfoRecord] {
    guard let app = app else { return [] }
    let root = app.resolvingSymlinksInPath().path
    var result: [ProcessInfoRecord] = []
    for p in all {
      let path = URL(fileURLWithPath: p.path).resolvingSymlinksInPath().path
      let appExec = Bundle(url: app)?.executableURL?.resolvingSymlinksInPath().path
      let daemonPath =
        path.hasPrefix(root + "/Contents/")
        && URL(fileURLWithPath: path).lastPathComponent == "multica"
      if path != appExec && !daemonPath { continue }
      let meta = selectedArguments(p.pid)
      if daemonPath, let meta = meta, !meta.daemonStart {
        continue
      }
      var profile: String?
      if let a = meta?.args, let i = a.firstIndex(of: "--profile"), i + 1 < a.count,
        a[i + 1].range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
      {
        profile = a[i + 1]
      }
      result.append(
        ProcessInfoRecord(
          pid: p.pid, parent: p.parent, started: p.started, path: path,
          role: daemonPath ? .daemon : .app, profile: profile, proxy: meta?.proxy))
    }
    let daemonPIDs = Set(result.filter { $0.role == .daemon }.map(\.pid))
    var descendants = daemonPIDs
    while true {
      let previous = descendants
      for p in all where descendants.contains(p.parent) { descendants.insert(p.pid) }
      if previous == descendants { break }
    }
    let runtimeNames = Set([
      "codex", "claude", "claude-code", "codebuddy", "gemini", "opencode", "aider", "goose", "hermes",
    ])
    for p in all
    where descendants.contains(p.parent)
      && runtimeNames.contains(URL(fileURLWithPath: p.path).lastPathComponent.lowercased())
    {
      result.append(
        ProcessInfoRecord(
          pid: p.pid, parent: p.parent, started: p.started, path: p.path, role: .runtime,
          proxy: selectedArguments(p.pid)?.proxy))
    }
    return result
  }
  func discoverServerCandidates(_ settings: Settings, draft: String) -> [ServerCandidate] {
    var origins: [String] = []
    if let app = discoverMultica(settings) {
      let root = app.resolvingSymlinksInPath().path + "/Contents/"
      for p in samples()
      where URL(fileURLWithPath: p.path).resolvingSymlinksInPath().path.hasPrefix(root)
        && URL(fileURLWithPath: p.path).lastPathComponent == "multica"
      {
        if let metadata = selectedArguments(p.pid), metadata.daemonStart,
          let origin = metadata.serverOrigin
        {
          origins.append(origin)
        }
      }
    }
    return ServerDiscovery.candidates(
      configured: draft.isEmpty ? settings.serverOrigin : draft,
      environment: ProcessInfo.processInfo.environment, daemonOrigins: origins)
  }
  func listenerOwner(_ endpoint: ProxyEndpoint?, all: [ProcSample]) -> String {
    guard let e = endpoint, ["127.0.0.1", "localhost", "::1"].contains(e.host) else {
      return endpoint == nil ? "无需显式代理／未发现" : "远程或自定义代理（软件未知）"
    }
    let r = command(
      "/usr/sbin/lsof", ["-nP", "-iTCP:\(e.port)", "-sTCP:LISTEN", "-Fp"], timeout: 3)
    let pids = r.output.split(separator: "\n").filter { $0.first == "p" }.compactMap {
      Int32($0.dropFirst())
    }
    guard let pid = pids.first, let p = all.first(where: { $0.pid == pid }) else {
      return "软件未知（未发现当前用户监听者）"
    }
    return proxySoftwareLabel(path: p.path)
  }
  func tcpReady(_ endpoint: ProxyEndpoint) -> Bool {
    let params = NWParameters.tcp
    let c = NWConnection(
      host: NWEndpoint.Host(endpoint.host), port: NWEndpoint.Port(rawValue: UInt16(endpoint.port))!,
      using: params)
    let sem = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var ok = false
    c.stateUpdateHandler = { s in
      switch s {
      case .ready:
        lock.lock()
        ok = true
        lock.unlock()
        sem.signal()
      case .failed: sem.signal()
      default: break
      }
    }
    c.start(queue: DispatchQueue.global(qos: .utility))
    _ = sem.wait(timeout: .now() + 1.5)
    c.cancel()
    lock.lock()
    defer { lock.unlock() }
    return ok
  }
  final class MetadataTail {
    private var offsets: [String: UInt64] = [:]
    private var partial: [String: Data] = [:]
    func read(_ processes: [ProcessInfoRecord]) -> MetadataEvent? {
      var latest: MetadataEvent?
      for p in processes where p.role == .daemon {
        guard let profile = p.profile else { continue }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
          ".multica/profiles"
        ).resolvingSymlinksInPath()
        let u = root.appendingPathComponent(profile).appendingPathComponent("daemon.log")
          .resolvingSymlinksInPath()
        guard u.path.hasPrefix(root.path + "/"),
          let size =
            (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?
            .uint64Value
        else { continue }
        let key = u.path
        guard let old = offsets[key] else {
          offsets[key] = size
          continue
        }  // Never import historical chat/log content.
        guard let f = try? FileHandle(forReadingFrom: u) else { continue }
        let start = size < old ? 0 : old
        try? f.seek(toOffset: start)
        let chunk = (try? f.read(upToCount: 65536)) ?? Data()
        try? f.close()
        offsets[key] = start + UInt64(chunk.count)
        if size < old { partial[key] = Data() }
        let combined = (partial[key] ?? Data()) + chunk
        var lines = combined.split(separator: 10, omittingEmptySubsequences: false)
        partial[key] = Data((lines.popLast() ?? Data.SubSequence()).suffix(4096))
        for line in lines {
          if let e = MetadataEvent.parseData(Data(line), now: Date()) { latest = e }
        }
      }
      return latest
    }
  }
#endif
