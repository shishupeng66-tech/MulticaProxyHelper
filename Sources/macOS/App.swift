#if os(macOS)
  import AppKit
  import UniformTypeIdentifiers
  import ServiceManagement
  import UserNotifications
  import Darwin
  #if SWIFT_PACKAGE
    import MPHCore
  #endif
  func alert(_ title: String, _ text: String, confirm: String? = nil) -> Bool {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = text
    if let c = confirm {
      a.addButton(withTitle: c)
      a.addButton(withTitle: "取消")
    } else {
      a.addButton(withTitle: "好")
    }
    NSApp.activate(ignoringOtherApps: true)
    return a.runModal() == .alertFirstButtonReturn
  }
  func networkText(_ e: NetworkEvidence) -> String {
    let df = DateFormatter()
    df.dateFormat = "HH:mm:ss"
    switch e {
    case .notTested: return "未验证／证据已过期"
    case .reachable(let t, let code): return "传输可达 HTTP \(code) · \(df.string(from:t))（非推理验证）"
    case .failed(let t, let code): return "探测失败 \(code) · \(df.string(from:t))"
    }
  }
  final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var status: NSStatusItem!
    var monitor: Monitor!
    let disk = Store()
    let probe = Probe()
    var window: NSWindow?
    var settingsWindow: NSWindow?
    var lockFD: Int32 = -1
    var probeScheduler = ProbeScheduler()
    var probeStatus = "网络探测尚未开始，本地监测继续运行。"
    var manualConfirmationActive = false
    var settingsMessage: NSTextField?
    var formHint: String?
    var menuTracking = false
    var pendingMenuUpdate = false
    var launchBusy = false
    var launchFailureWindow: NSWindow?
    var lastLaunchFailure: String?
    func applicationDidFinishLaunching(_ notification: Notification) {
      do {
        try FileManager.default.createDirectory(
          at: supportRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
      } catch {
        _ = alert("无法启动", "无法建立工具自身的数据目录。")
        NSApp.terminate(nil)
        return
      }
      lockFD = Darwin.open(
        supportRoot.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC,
        0o600)
      guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
        NSRunningApplication.runningApplications(withBundleIdentifier: helperID).first(where: {
          $0.processIdentifier != getpid()
        })?.activate(options: [.activateIgnoringOtherApps])
        NSApp.terminate(nil)
        return
      }
      status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      status.button?.title = "MPH · 检查中"
      monitor = Monitor(settings: VerifiedLauncher.simplifiedSettings(disk), disk: disk)
      monitor.onChange = { [weak self] in
        self?.updateMenu()
        self?.automaticProbes()
      }
      updateMenu()
      monitor.start()
      if let warning = disk.loadWarning {
        monitor.setExternalIssue("settings", Finding(.insufficientEvidence, warning))
      }
      // Double-click opens Multica; configuration is never a prerequisite.
      if CommandLine.arguments.contains("--settings") { showSettings(nil) }
      else { startMultica() }
    }
    func applicationWillTerminate(_ notification: Notification) {
      monitor?.stop()
      if lockFD >= 0 {
        flock(lockFD, LOCK_UN)
        Darwin.close(lockFD)
      }
    }
    func menuWillOpen(_ menu: NSMenu) { menuTracking = true }
    func menuDidClose(_ menu: NSMenu) {
      menuTracking = false
      if pendingMenuUpdate {
        pendingMenuUpdate = false
        updateMenu()
      }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
      startMultica()
      return true
    }
    func updateMenu() {
      guard !menuTracking else {
        pendingMenuUpdate = true
        return
      }
      let s = monitor.snapshot
      let menu = NSMenu()
      menu.delegate = self
      func text(_ t: String) {
        let item = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
      }
      func action(_ t: String, _ sel: Selector) {
        let i = NSMenuItem(title: t, action: sel, keyEquivalent: "")
        i.target = self
        menu.addItem(i)
      }
      let ready =
        s.findings.isEmpty && s.processes.contains { $0.role == .app }
        && s.processes.contains { $0.role == .daemon }
      status.button?.title = ready ? "MPH · 环境匹配" : "MPH · 需检查"
      text(ready ? "总体状态：运行环境正常" : "总体状态：" + (s.findings.first?.text ?? (s.processes.contains{$0.role == .app} ? "正在检查" : "Multica 未打开")))
      text("代理：\(s.policyError != nil ? "需检查" : s.portReady == false ? "不可用" : s.policy?.proxies.isEmpty == true ? "直接连接" : s.portReady == true ? "可用" : "检查中")")
      text("Multica：\(s.processes.contains{$0.role == .app} ? "运行中" : "未运行")")
      let daemons = s.processes.filter { $0.role == .daemon }
      let daemonStatus = s.policy.map { policy in
        daemons.isEmpty ? "未运行" : daemons.map { matchEnvironment($0, policy).rawValue }.joined(separator: "、")
      } ?? "尚未确认"
      text("Daemon 代理：\(daemonStatus)")
      menu.addItem(.separator())
      action("打开 Multica", #selector(startMultica))
      action("立即检测", #selector(refreshNow))
      action("高级设置…", #selector(showSettings))
      action("退出工具", #selector(quit))
      status.menu = menu
    }
    @objc func refreshNow() { monitor.refresh() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func about() {
      _ = alert(
        helperName + " " + helperVersion,
        "独立菜单栏测试版。只观察，不接管 Daemon。\n真实模型调用在本 MVP 中未启用：模型权限/额度无法仅凭网络探测确认，均显示未知。后续必须经过用户逐次授权及隔离验证才会支持。\n此构建无 Developer ID／公证，不保证通过第二台 Mac 的 Gatekeeper。不要关闭安全机制。"
      )
    }
    @objc func toggleLogin() {
      do {
        if SMAppService.mainApp.status == .enabled {
          try SMAppService.mainApp.unregister()
        } else {
          let expected = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Applications/Multica Proxy Helper.app"
          ).path
          guard
            Bundle.main.bundleURL.resolvingSymlinksInPath().path
              == URL(fileURLWithPath: expected).resolvingSymlinksInPath().path
          else {
            _ = alert("请先独立安装", "登录项仅对已安装的 Proxy Helper 启用，不注册临时构建或磁盘映像内的路径。")
            return
          }
          guard alert("启用登录启动？", "登录时打开本工具及 Multica，不接管 Daemon，不修改全局代理。可在系统设置中撤销。", confirm: "启用")
          else { return }
          try SMAppService.mainApp.register()
        }
        updateMenu()
      } catch { _ = alert("登录项未完成", "请检查系统设置中的登录项授权。工具未更改 Multica 或 Daemon。") }
    }
    @objc func startMultica() {
      guard !launchBusy else { return }
      launchBusy = true
      let settings = monitor.settings
      disk.log(.launchRequested)
      DispatchQueue.global(qos: .utility).async {
        var failure: String?
        do {
          guard let app = discoverMultica(settings) else {
            throw HelperError.invalid("未找到 Multica。请先安装官方客户端，或在高级设置中选择应用。")
          }
          if inspect(app, samples()).contains(where: { $0.role == .app }) {
            // Existing windows come first. No mutation of existing process environments.
            let result = command("/usr/bin/open", ["-a", app.path], timeout: 5)
            guard result.code == 0 else { throw HelperError.invalid("暂时无法打开已有窗口，请在 Dock 中打开 Multica。") }
          } else {
            if self.disk.loadWarning != nil { throw HelperError.invalid("设置无法读取，请从高级设置修正后再启动；已有 Multica 不受影响。") }
            _ = try VerifiedLauncher.run("launch", settings: settings, app: app)
            self.disk.log(.launchConfirmed)
          }
        } catch {
          failure = error.localizedDescription
          self.disk.log(.launchUnconfirmed)
        }
        DispatchQueue.main.async {
          self.launchBusy = false
          self.monitor.setExternalIssue("launch", failure.map { Finding(.insufficientEvidence, $0) })
          self.monitor.refresh()
          self.updateMenu()
          if let failure = failure {
            // A user-triggered launch must explain refusal; never use a blocking alert.
            if self.lastLaunchFailure != failure || self.launchFailureWindow?.isVisible != true {
              self.showText(title: "Multica 未打开", text: failure + "\n\n本工具没有停止任何任务。请确认任务已结束后再进行维护。高级设置始终可从菜单栏打开。")
              self.launchFailureWindow = self.window
              self.lastLaunchFailure = failure
            } else {
              self.launchFailureWindow?.makeKeyAndOrderFront(nil)
              NSApp.activate(ignoringOtherApps: true)
            }
          } else {
            self.launchFailureWindow?.close()
            self.launchFailureWindow = nil
            self.lastLaunchFailure = nil
          }
          // Timer-based checks never open windows; only an explicit launch failure does.

        }
      }
    }

    @objc func repair() {
      _ = alert(
        "安全修复建议",
        "1. 先检查代理软件、端口和设置；必要时手动恢复代理。\n2. 若环境不匹配，已有进程不能热改环境。请先人工确认任务结束并批准维护窗口。\n3. 通过 Multica 自己的正常退出流程维护后再使用启动入口。\n本 MVP 不执行退出、重启、强杀、Daemon 身份重置或任务排空。任务状态未知时不认为可以安全重启。"
      )
    }
    @objc func diagnostics() {
      let s = monitor.snapshot
      var lines = [
        "Multica Proxy Helper \(helperVersion) · 实际观察（无演示数据）", "检查：\(s.date)",
        "模式：\(monitor.settings.mode.rawValue)", "策略来源：\(s.policy?.source ?? "未知")",
        "服务器传输探测：\(networkText(monitor.fresh(monitor.serverEvidence)))",
        "模型域名传输探测：\(networkText(monitor.fresh(monitor.modelEvidence)))", "模型认证/额度：未知（未执行推理）",
      ]
      if let p = s.policy {
        for (k, v) in p.proxies.sorted(by: { $0.key < $1.key }) { lines.append("\(k): \(v.url)") }
        lines.append("NO_PROXY: \(p.bypass.joined(separator:","))")
        if let w = p.warning { lines.append(w) }
      }
      for p in s.processes {
        lines.append(
          "\(p.role.rawValue) PID \(p.pid) PPID \(p.parent) · \(p.started) · \(s.policy.map{matchEnvironment(p,$0).rawValue} ?? "未知")"
        )
      }
      lines += s.findings.map(\.text)
      lines.append("网络探测只证明传输；HTTP 401/403/429 不直接认定认证或额度。SOCKS/TUN/PAC 与 Runtime 的实际行为需独立验收。")
      showText(title: "高级诊断", text: lines.joined(separator: "\n"))
    }
    func showText(title: String, text: String) {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 650, height: 450),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
      w.title = title
      w.isReleasedWhenClosed = false
      let scroll = NSScrollView(frame: w.contentView!.bounds)
      scroll.autoresizingMask = [.width, .height]
      scroll.hasVerticalScroller = true
      let t = NSTextView(frame: scroll.bounds)
      t.string = text
      t.isEditable = false
      t.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
      t.textContainerInset = NSSize(width: 15, height: 15)
      scroll.documentView = t
      w.contentView?.addSubview(scroll)
      w.center()
      w.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      window = w
    }
    func displayProbeStatus(_ text: String, pause: ProbePause? = nil) {
      probeStatus = text
      monitor.setExternalIssue("probe", pause.map { Finding(.probePaused, $0.message) })
      settingsMessage?.stringValue = formHint ?? text
      updateMenu()
    }
    @objc func probeNow() {
      switch ProbeScheduler.readiness(
        monitor.settings, policyAvailable: monitor.snapshot.policy != nil)
      {
      case .failure:
        requestProbes(automatic: false)
        showSettings(nil)
        return
      case .success: break
      }
      manualConfirmationActive = true
      let accepted = alert(
        "进行无推理网络探测？", "只向设置中的目标发送无认证 HEAD 请求，不调用模型但会产生网络流量。TLS 验证保持开启。", confirm: "探测")
      manualConfirmationActive = false
      if accepted { requestProbes(automatic: false) }
    }
    func automaticProbes() {
      guard !manualConfirmationActive else { return }
      requestProbes(automatic: true)
    }
    func requestProbes(automatic: Bool) {
      let decision = probeScheduler.decide(
        settings: monitor.settings, policyAvailable: monitor.snapshot.policy != nil,
        automatic: automatic, now: Date())
      switch decision {
      case .disabled: displayProbeStatus("自动网络探测已关闭，本地监测继续运行。")
      case .paused(let reason): displayProbeStatus(reason.message, pause: reason)
      case .waiting: displayProbeStatus("网络探测进行中；设置始终可用。")
      case .cooldown: displayProbeStatus("低频网络探测等待下一周期；模型实测未执行。")
      case .run(let run):
        let settingsAtStart = monitor.settings
        let detail =
          settingsAtStart.modelOrigin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          ? "模型域名未配置，已跳过。" : "不发送模型推理请求。"
        displayProbeStatus("正在探测已配置目标。" + detail)
        var remaining = run.targets.count
        var failed = false
        for target in run.targets {
          probe.run(origin: target.url, policy: monitor.snapshot.policy, server: target.server) {
            [weak self] result in
            guard let self = self else { return }
            if self.probeScheduler.isCurrent(run, settings: self.monitor.settings) {
              if target.server {
                self.monitor.serverEvidence = result
              } else {
                self.monitor.modelEvidence = result
              }
            }
            if case .failed = result { failed = true }
            remaining -= 1
            if remaining == 0 {
              self.probeScheduler.finish(
                run, settings: self.monitor.settings, failed: failed, now: Date())
              self.disk.log(.probeCompleted)
              self.monitor.refresh()
            }
          }
        }
      }
    }
    var serverCandidates: [ServerCandidate] = []
    var serverPicker: NSPopUpButton?
    var discoveringServer = false
    @objc func discoverServer() {
      guard !discoveringServer else { return }
      discoveringServer = true
      settingsMessage?.stringValue = "正在只读识别服务器候选，不读取认证或业务内容…"
      let current = monitor.settings
      let draft = fields["server"]?.stringValue ?? ""
      DispatchQueue.global(qos: .utility).async {
        let result = discoverServerCandidates(current, draft: draft)
        DispatchQueue.main.async {
          self.discoveringServer = false
          guard self.settingsWindow?.isVisible == true else { return }
          self.serverCandidates = result
          self.serverPicker?.removeAllItems()
          if result.isEmpty {
            self.serverPicker?.addItem(withTitle: "未识别到可靠候选")
          } else {
            self.serverPicker?.addItems(withTitles: result.map { $0.origin + " · " + $0.source })
          }
          self.settingsMessage?.stringValue =
            result.isEmpty ? "没有可靠候选。请手动填写完整地址；不会猜测协议或扫描工作区。" : "请选择候选后点击采用；不会自动覆盖或保存已有地址。"
        }
      }
    }
    @objc func useServerCandidate() {
      guard let picker = serverPicker, serverCandidates.indices.contains(picker.indexOfSelectedItem)
      else {
        settingsMessage?.stringValue = "请先识别并选择候选。"
        return
      }
      fields["server"]?.stringValue = serverCandidates[picker.indexOfSelectedItem].origin
      settingsMessage?.stringValue = "候选仅填入表单；点击保存设置才会生效。"
    }
    var fields: [String: NSTextField] = [:]
    var mode: NSPopUpButton!
    var boxes: [String: NSButton] = [:]
    @objc func showSettings(_ sender: Any?) {
      if let existing = settingsWindow, existing.isVisible {
        existing.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return
      }
      formHint = nil
      fields = [:]
      boxes = [:]
      let s = monitor.settings
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 680, height: min(740, (NSScreen.main?.visibleFrame.height ?? 900) - 100)), styleMask: [.titled, .closable],
        backing: .buffered, defer: false)
      w.title = "高级设置（通常无需填写）"
      w.isReleasedWhenClosed = false
      let stack = NSStackView()
      stack.orientation = .vertical
      stack.alignment = .leading
      stack.spacing = 9
      stack.translatesAutoresizingMaskIntoConstraints = false
      let scroll = NSScrollView(frame: w.contentView!.bounds)
      scroll.autoresizingMask = [.width, .height]
      scroll.hasVerticalScroller = true
      let document = NSView()
      document.translatesAutoresizingMaskIntoConstraints = false
      scroll.documentView = document
      w.contentView!.addSubview(scroll)
      document.addSubview(stack)
      NSLayoutConstraint.activate([
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
        stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
        stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 18),
        stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -18),
      ])
      let intro = NSTextField(
        wrappingLabelWithString: "双击即打开 Multica，正常使用无需填写。网络探测与任务诊断默认关闭；此处只用于排查或自动识别失败。")
      stack.addArrangedSubview(intro)
      intro.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
      mode = NSPopUpButton()
      mode.addItems(withTitles: ["自动识别", "手动代理", "直接连接（明确选择）"])
      mode.selectItem(at: ProxyMode.allCases.firstIndex(of: s.mode) ?? 0)
      stack.addArrangedSubview(mode)
      func row(_ key: String, _ label: String, _ value: String, _ choose: Bool = false) {
        let line = NSStackView()
        line.orientation = .horizontal
        line.spacing = 8
        let l = NSTextField(labelWithString: label)
        l.widthAnchor.constraint(equalToConstant: 135).isActive = true
        let f = NSTextField(string: value)
        f.placeholderString = "可留空"
        fields[key] = f
        line.addArrangedSubview(l)
        line.addArrangedSubview(f)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(line)
        line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        f.widthAnchor.constraint(greaterThanOrEqualToConstant: 335).isActive = true
        if choose {
          let b = NSButton(title: "选择…", target: self, action: #selector(chooseApp))
          b.identifier = NSUserInterfaceItemIdentifier(key)
          line.addArrangedSubview(b)
        }
      }
      row("multica", "Multica 应用", s.multicaPath, true)
      row("preferred", "代理软件（可选）", s.preferredProxyApp, true)
      row("http", "HTTP 代理", s.httpProxy)
      row("https", "HTTPS 用途代理", s.httpsProxy)
      row("socks", "SOCKS 代理", s.socksProxy)
      row("server", "服务器完整地址", s.serverOrigin)
      let discover = NSButton(
        title: "识别服务器候选（只读，不自动覆盖）…", target: self, action: #selector(discoverServer))
      stack.addArrangedSubview(discover)
      let picker = NSPopUpButton()
      picker.addItem(withTitle: "请先点击识别服务器候选")
      stack.addArrangedSubview(picker)
      picker.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
      serverPicker = picker
      serverCandidates = []
      let adopt = NSButton(
        title: "采用选中候选（不自动保存）", target: self, action: #selector(useServerCandidate))
      stack.addArrangedSubview(adopt)
      row("model", "模型 HTTPS 域名", s.modelOrigin)
      row("bypass", "额外绕过（逗号）", s.extraBypass)
      for (key, title, value) in [
        ("required", "必须使用代理（未就绪时报错，不自动直连）", s.requireProxy),
        ("metadata", "仅增量提取任务完成诊断事件（启动后新事件，无正文）", s.taskMetadata),
        ("probes", "允许低频 HEAD 网络探测（不调用模型，有网络流量）", s.networkProbes),
        ("notifications", "允许异常通知（系统将请求权限）", s.notifications),
      ] {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = value ? .on : .off
        boxes[key] = b
        stack.addArrangedSubview(b)
      }
      let note = NSTextField(
        wrappingLabelWithString:
          "启动与监测共用旧版核心：自动识别系统及继承环境，不扫描端口、不猜测代理。PAC 无法解析时需手动配置；TUN 不保证可验证。服务器及模型目标均可留空。")
      stack.addArrangedSubview(note)
      note.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
      let message = NSTextField(wrappingLabelWithString: probeStatus)
      stack.addArrangedSubview(message)
      message.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
      settingsMessage = message
      let save = NSButton(title: "保存设置", target: self, action: #selector(saveSettings))
      save.bezelStyle = .rounded
      stack.addArrangedSubview(save)
      let actions = NSStackView()
      actions.orientation = .horizontal
      for (title, selector) in [("高级诊断", #selector(diagnostics)), ("手动网络探测", #selector(probeNow)), ("修复建议", #selector(repair)), ("工具登录启动", #selector(toggleLogin))] {
        actions.addArrangedSubview(NSButton(title: title, target: self, action: selector))
      }
      stack.addArrangedSubview(actions)
      w.center()
      w.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      settingsWindow = w
    }
    @objc func chooseApp(_ sender: NSButton) {
      let p = NSOpenPanel()
      p.canChooseDirectories = false
      p.canChooseFiles = true
      p.allowedContentTypes = [.applicationBundle]
      if p.runModal() == .OK, let u = p.url {
        fields[sender.identifier!.rawValue]?.stringValue = u.path
      }
    }
    @objc func saveSettings() {
      var s = Settings()
      s.mode = ProxyMode.allCases[mode.indexOfSelectedItem]
      s.multicaPath = fields["multica"]!.stringValue
      s.preferredProxyApp = fields["preferred"]!.stringValue
      s.httpProxy = fields["http"]!.stringValue
      s.httpsProxy = fields["https"]!.stringValue
      s.socksProxy = fields["socks"]!.stringValue
      s.serverOrigin = fields["server"]!.stringValue
      s.modelOrigin = fields["model"]!.stringValue
      s.extraBypass = fields["bypass"]!.stringValue
      s.requireProxy = boxes["required"]!.state == .on
      s.taskMetadata = boxes["metadata"]!.state == .on
      s.notifications = boxes["notifications"]!.state == .on
      s.networkProbes = boxes["probes"]!.state == .on
      do {
        for value in [s.httpProxy, s.httpsProxy, s.socksProxy] where !value.isEmpty {
          _ = try ProxyEndpoint(value)
        }
        if !s.serverOrigin.isEmpty { _ = try Policy.origin(s.serverOrigin, server: true) }
        if !s.modelOrigin.isEmpty { _ = try Policy.origin(s.modelOrigin, server: false) }
        if !s.multicaPath.isEmpty,
          Bundle(path: s.multicaPath)?.bundleIdentifier != "ai.multica.desktop"
        {
          throw HelperError.invalid("所选应用不是已识别的官方 Multica bundle。")
        }
        try disk.save(s)
        let ask = s.notifications && !monitor.settings.notifications
        monitor.settings = s
        monitor.serverEvidence = .notTested
        monitor.modelEvidence = .notTested
        monitor.setExternalIssue("settings", nil)
        disk.log(.settingsSaved)
        formHint = nil
        settingsMessage?.stringValue = "设置已保存；后台状态将在检查后更新。"
        monitor.refresh()
        if ask {
          UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
            _, _ in
          }
        }
      } catch {
        let message = "设置未保存：" + error.localizedDescription
        formHint = message
        settingsMessage?.stringValue = message
        monitor.setExternalIssue("settings", Finding(.insufficientEvidence, message))
        updateMenu()
      }
    }
  }
#endif
