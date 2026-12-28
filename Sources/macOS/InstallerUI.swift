#if os(macOS)
  import AppKit
  import Darwin
  #if SWIFT_PACKAGE
    import MPHCore
  #endif
  final class InstallerDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var fd: Int32 = -1
    let engine = InstallerEngine(
      applications: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Applications", isDirectory: true), data: supportRoot)
    func applicationDidFinishLaunching(_ notification: Notification) {
      try? FileManager.default.createDirectory(
        at: supportRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      fd = Darwin.open(
        supportRoot.appendingPathComponent("installer.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
      guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        _ = alert("已有安装操作", "请关闭其他 Proxy Helper 安装器后重试。")
        NSApp.terminate(nil)
        return
      }
      window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 580, height: 370), styleMask: [.titled, .closable],
        backing: .buffered, defer: false)
      window.title = "Multica Proxy Helper 独立安装器"
      window.isReleasedWhenClosed = false
      let stack = NSStackView()
      stack.orientation = .vertical
      stack.alignment = .leading
      stack.spacing = 15
      stack.translatesAutoresizingMaskIntoConstraints = false
      window.contentView!.addSubview(stack)
      NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
        stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
        stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 24),
      ])
      stack.addArrangedSubview(
        NSTextField(
          wrappingLabelWithString:
            "0.1.0 内部测试构建 · 未 Developer ID 签名／未公证\n安装到您自己的 Applications 目录。不修改官方 Multica，不注册登录项，不启动 Daemon。\n升级／卸载前只需退出 Proxy Helper 自身。所有操作均需您点击确认。"
        ))
      for (title, sel) in [
        ("安装／升级到此用户…", #selector(installApp)), ("回滚上一版本及配置…", #selector(rollback)),
        ("卸载本工具（保留设置和备份）…", #selector(uninstall)), ("退出安装器", #selector(quit)),
      ] {
        let b = NSButton(title: title, target: self, action: sel)
        b.bezelStyle = .rounded
        stack.addArrangedSubview(b)
      }
      window.center()
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
      if fd >= 0 {
        flock(fd, LOCK_UN)
        Darwin.close(fd)
      }
    }
    var running: Bool {
      if !NSRunningApplication.runningApplications(withBundleIdentifier: helperID).isEmpty {
        return true
      }
      let lock = Darwin.open(
        supportRoot.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
      guard lock >= 0 else { return true }
      defer { Darwin.close(lock) }
      if flock(lock, LOCK_EX | LOCK_NB) != 0 { return true }
      flock(lock, LOCK_UN)
      return false
    }
    func validate(_ url: URL) throws {
      guard
        command("/usr/bin/codesign", ["--verify", "--strict", "--deep", url.path], timeout: 10).code
          == 0
      else { throw HelperError.invalid("应用完整性验证失败，未安装。测试版仅本地临时签名，不等同于可信发布者签名。") }
    }
    @objc func installApp() {
      guard
        alert("安装／升级？", "只写入本用户的 Proxy Helper 应用及其备份。不会自动打开监测器，也不会修改或重启 Multica。", confirm: "安装／升级")
      else { return }
      do {
        guard
          let payload = Bundle.main.resourceURL?.appendingPathComponent(
            "Payload/Multica Proxy Helper.app")
        else { throw HelperError.invalid("缺少安装载荷。") }
        try engine.install(source: payload, running: running, validate: validate)
        _ = alert("安装完成", "请在用户 Applications 中手动打开 Multica Proxy Helper 并配置。未启动新后台服务。")
      } catch { _ = alert("安装未完成", error.localizedDescription) }
    }
    @objc func rollback() {
      guard alert("回滚工具？", "恢复最近一个工具备份及备份时的本工具设置；不改变官方 Multica。", confirm: "回滚") else { return }
      do {
        try engine.rollback(running: running, validate: validate)
        _ = alert("已回滚", "未启动应用或 Daemon。")
      } catch { _ = alert("未回滚", error.localizedDescription) }
    }
    @objc func uninstall() {
      guard !running else {
        _ = alert("请先退出工具", "只需退出菜单栏 Proxy Helper，不要退出 Multica 或 Daemon。")
        return
      }
      guard
        alert(
          "卸载 Proxy Helper？", "移除工具 App；保留设置、备份和有保留期限的诊断文件。取消本工具登录项。不处理现有 Multica 进程。",
          confirm: "卸载")
      else { return }
      do {
        guard engine.identifier(engine.destination) == helperID else {
          throw HelperError.invalid("目标不是本工具。")
        }
        try validate(engine.destination)
        let executable = engine.destination.appendingPathComponent(
          "Contents/MacOS/MulticaProxyHelper")
        let r = command(executable.path, ["--disable-login"], timeout: 15)
        guard r.code == 0 else { throw HelperError.invalid("登录项撤销未确认。请先在系统设置中关闭本工具登录项，再重试。") }
        try engine.uninstall(running: running)
        _ = alert("工具已卸载", "Multica 与现有任务未受影响。设置和备份仍保留在本工具目录。")
      } catch { _ = alert("卸载未完成", error.localizedDescription) }
    }
    @objc func quit() { NSApp.terminate(nil) }
  }
#endif
