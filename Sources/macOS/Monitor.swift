#if os(macOS)
  import AppKit
  import Foundation
  import Network
  import SystemConfiguration
  import UserNotifications
  #if SWIFT_PACKAGE
    import MPHCore
  #endif
  struct Snapshot {
    var date = Date()
    var app: URL?
    var processes: [ProcessInfoRecord] = []
    var policy: Policy?
    var policyError: String?
    var portReady: Bool?
    var software = "未检查"
    var proxyAppMissing = false
    var findings: [Finding] = []
    var replaced = false
  }
  final class Monitor {
    private var timer: Timer?
    private var pending: DispatchWorkItem?
    private var busy = false
    private var store: SCDynamicStore?
    private var runSource: CFRunLoopSource?
    private let pathMonitor = NWPathMonitor()
    private var processSources: [Int32: DispatchSourceProcess] = [:]
    private var observers: [NSObjectProtocol] = []
    private var tracker = ReplacementTracker()
    private var lastPolicy: String?
    private var tail = MetadataTail()
    private var lastNotice = ""
    private let startedAt = Date()
    private var noticeLimiter = NoticeLimiter()
    private var externalIssues: [String: Finding] = [:]
    private var baseFindings: [Finding] = []
    let disk: Store
    var settings: Settings {
      didSet {
        if oldValue.taskMetadata != settings.taskMetadata {
          tail = MetadataTail()
          lastTask = nil
        }
      }
    }
    var snapshot = Snapshot()
    var lastTask: MetadataEvent?
    var serverEvidence: NetworkEvidence = .notTested
    var modelEvidence: NetworkEvidence = .notTested
    var onChange: (() -> Void)?
    init(settings: Settings, disk: Store) {
      self.settings = settings
      self.disk = disk
    }
    func start() {
      timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
        self?.refresh()
      }
      var context = SCDynamicStoreContext(
        version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
        copyDescription: nil)
      store = SCDynamicStoreCreate(
        nil, "MulticaProxyHelper" as CFString,
        { _, _, info in
          guard let info = info else { return }
          let m = Unmanaged<Monitor>.fromOpaque(info).takeUnretainedValue()
          DispatchQueue.main.async { m.schedule() }
        }, &context)
      if let store = store {
        _ = SCDynamicStoreSetNotificationKeys(
          store, nil,
          ["State:/Network/Global/Proxies", "State:/Network/Service/.*/Proxies"] as CFArray)
        runSource = SCDynamicStoreCreateRunLoopSource(nil, store, 0)
        if let s = runSource { CFRunLoopAddSource(CFRunLoopGetMain(), s, .defaultMode) }
      }
      pathMonitor.pathUpdateHandler = { [weak self] _ in
        DispatchQueue.main.async { self?.schedule() }
      }
      pathMonitor.start(queue: DispatchQueue(label: "mph.path"))
      for n in [
        NSWorkspace.didLaunchApplicationNotification,
        NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didWakeNotification,
      ] {
        observers.append(
          NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) {
            [weak self] _ in self?.schedule()
          })
      }
      observers.append(
        NSWorkspace.shared.notificationCenter.addObserver(
          forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.pending?.cancel() })
      disk.log(.started)
      refresh()
    }
    func stop() {
      timer?.invalidate()
      pending?.cancel()
      pathMonitor.cancel()
      for s in processSources.values { s.cancel() }
      for o in observers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
      if let s = runSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .defaultMode) }
      disk.log(.stopped)
    }
    func schedule() {
      pending?.cancel()
      let w = DispatchWorkItem { [weak self] in self?.refresh() }
      pending = w
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }
    func refresh() {
      guard !busy else { return }
      busy = true
      let settings = self.settings
      let tail = self.tail
      DispatchQueue.global(qos: .utility).async {
        var s = Snapshot()
        s.app = discoverMultica(settings)
        let all = samples()
        s.processes = inspect(s.app, all)
        do {
          s.policy = try VerifiedLauncher.policy(settings, app: s.app)
        } catch { s.policyError = error.localizedDescription }
        if let policy = s.policy {
          let endpoints = Array(Set(policy.proxies.values.map(\.url))).compactMap {
            try? ProxyEndpoint($0)
          }
          s.portReady = endpoints.isEmpty ? nil : endpoints.allSatisfy { tcpReady($0) }
          s.software = listenerOwner(endpoints.first, all: all)
        }
        if !settings.preferredProxyApp.isEmpty {
          let prefix =
            URL(fileURLWithPath: settings.preferredProxyApp).resolvingSymlinksInPath().path + "/"
          s.proxyAppMissing = !all.contains { $0.path.hasPrefix(prefix) }
        }
        let task = settings.taskMetadata ? tail.read(s.processes) : nil
        DispatchQueue.main.async {
          guard self.settings == settings else {
            self.busy = false
            self.refresh()
            return
          }
          let fingerprint = s.policy.map {
            digest(
              $0.expected.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(
                separator: "\n"))
          }
          let changed = self.lastPolicy != nil && fingerprint != self.lastPolicy
          if changed { self.disk.log(.policyChanged) }
          self.lastPolicy = fingerprint
          s.replaced = self.tracker.update(s.processes)
          if s.replaced { self.disk.log(.daemonReplaced) }
          s.findings = Doctor.diagnose(
            policy: s.policy, policyError: s.policyError, processes: s.processes,
            portReady: s.portReady, proxyAppMissing: s.proxyAppMissing, changed: changed,
            server: self.fresh(self.serverEvidence), model: self.fresh(self.modelEvidence))
          self.baseFindings = s.findings
          s.findings = self.mergedFindings()
          if let task = task { self.lastTask = task }
          self.snapshot = s
          self.busy = false
          self.watch(s.processes)
          self.disk.log(.checked)
          self.notify(s.findings)
          self.onChange?()
        }
      }
    }
    func fresh(_ e: NetworkEvidence) -> NetworkEvidence {
      switch e {
      case .notTested: return .notTested
      case .reachable(let t, _), .failed(let t, _):
        return Date().timeIntervalSince(t) > 300 ? .notTested : e
      }
    }
    private func watch(_ processes: [ProcessInfoRecord]) {
      let desired = Set(processes.map(\.pid))
      for pid in Array(processSources.keys) where !desired.contains(pid) {
        processSources.removeValue(forKey: pid)?.cancel()
      }
      for pid in desired where processSources[pid] == nil {
        let s = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        s.setEventHandler { [weak self] in self?.schedule() }
        processSources[pid] = s
        s.resume()
      }
    }
    private func mergedFindings() -> [Finding] {
      baseFindings + externalIssues.keys.sorted().compactMap { externalIssues[$0] }
    }
    func setExternalIssue(_ key: String, _ finding: Finding?) {
      guard externalIssues[key] != finding else { return }
      externalIssues[key] = finding
      snapshot.findings = mergedFindings()
      notify(snapshot.findings)
      // No onChange recursion: the controller updates its non-modal views directly.
    }
    private func notify(_ fs: [Finding]) {
      let key = fs.map { $0.code.rawValue + ":" + $0.text }.sorted().joined(separator: "|")
      if key != lastNotice {
        disk.log(.findingChanged)
        lastNotice = key
      }
      guard Date().timeIntervalSince(startedAt) >= 15, settings.notifications, noticeLimiter.shouldSend(key, now: Date()) else { return }
      guard !fs.isEmpty else { return }
      let c = UNMutableNotificationContent()
      c.title = helperName
      c.body = fs.first?.text ?? "异常条件已变化，请查看证据时间；未知或过期状态不代表已经恢复。"
      let req = UNNotificationRequest(identifier: "mph.status", content: c, trigger: nil)
      let center = UNUserNotificationCenter.current()
      center.getNotificationSettings { settings in
        if settings.authorizationStatus == .notDetermined {
          // Ask only when a persistent abnormal condition warrants a notification.
          // OS authorization is non-blocking; settings/menu remain accessible.
          center.requestAuthorization(options: [.alert]) { granted, _ in
            if granted { center.add(req, withCompletionHandler: nil) }
          }
        } else if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
          center.add(req, withCompletionHandler: nil)
        }
      }
    }
  }
  final class Probe: NSObject, URLSessionTaskDelegate {
    private var sessions: [URLSession] = []
    func run(
      origin: URL, policy: Policy?, server: Bool, completion: @escaping (NetworkEvidence) -> Void
    ) {
      let c = URLSessionConfiguration.ephemeral
      c.timeoutIntervalForRequest = 8
      c.timeoutIntervalForResource = 10
      c.httpShouldSetCookies = false
      c.httpCookieStorage = nil
      c.urlCredentialStorage = nil
      c.urlCache = nil
      var proxy: [AnyHashable: Any] = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
      if !server, let policy = policy, !policy.shouldBypass(origin.host ?? "") {
        if let p = policy.proxies["http_proxy"] {
          proxy["HTTPEnable"] = 1
          proxy["HTTPProxy"] = p.host
          proxy["HTTPPort"] = p.port
        }
        if let p = policy.proxies["https_proxy"] {
          proxy["HTTPSEnable"] = 1
          proxy["HTTPSProxy"] = p.host
          proxy["HTTPSPort"] = p.port
        }
        // URLSession SOCKS / TLS-to-proxy behavior differs from Runtime clients: refuse unsupported probe routes.
        if policy.proxies.values.contains(where: { $0.scheme != "http" })
          && policy.proxies["https_proxy"] == nil
        {
          completion(.failed(Date(), -20001))
          return
        }
        if let p = policy.proxies["https_proxy"], p.scheme != "http" {
          completion(.failed(Date(), -20001))
          return
        }
      }
      c.connectionProxyDictionary = proxy
      let session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
      sessions.append(session)
      var req = URLRequest(url: origin)
      req.httpMethod = "HEAD"
      session.dataTask(with: req) { [weak self] _, response, error in
        let result: NetworkEvidence
        if let error = error as NSError? {
          result = .failed(Date(), error.code)
        } else if let r = response as? HTTPURLResponse {
          result = .reachable(Date(), r.statusCode)
        }  // ANY HTTP response proves transport, NOT app health/auth/quota.
        else {
          result = .failed(Date(), -20002)
        }
        session.finishTasksAndInvalidate()
        DispatchQueue.main.async {
          self?.sessions.removeAll { $0 === session }
          completion(result)
        }
      }.resume()
    }
    private func handleChallenge(
      _ challenge: URLAuthenticationChallenge,
      completion: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
      if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
        completion(.performDefaultHandling, nil)
      } else {
        completion(.cancelAuthenticationChallenge, nil)
      }
    }
    func urlSession(
      _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
      completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) { handleChallenge(challenge, completion: completionHandler) }
    func urlSession(
      _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
      completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) { handleChallenge(challenge, completion: completionHandler) }
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
  }
#endif
