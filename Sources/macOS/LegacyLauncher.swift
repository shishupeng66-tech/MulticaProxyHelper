#if os(macOS)
import AppKit
import Foundation
#if SWIFT_PACKAGE
import MPHCore
#endif

/// Packaging bridge only. Do not reimplement the validated launch algorithm here.
enum VerifiedLauncher {
  static func config(_ s: Settings) -> [String: Any] {
    ["mode": s.mode.rawValue, "http_proxy": s.httpProxy, "https_proxy": s.httpsProxy,
     "all_proxy": s.socksProxy, "require_proxy": s.requireProxy, "extra_no_proxy": s.extraBypass]
  }
  static func run(_ operation: String, settings: Settings, app: URL?) throws -> [String: Any] {
    guard let resources = Bundle.main.resourceURL else { throw HelperError.invalid("启动组件缺失，请重新安装本工具。") }
    #if arch(arm64)
    let arch = "aarch64"
    #else
    let arch = "x86_64"
    #endif
    let python = resources.appendingPathComponent("Python/\(arch)/bin/python3")
    let script = resources.appendingPathComponent("Legacy/bridge.py")
    guard FileManager.default.isExecutableFile(atPath: python.path), FileManager.default.fileExists(atPath: script.path)
    else { throw HelperError.invalid("启动组件缺失，请重新安装本工具；不需要安装开发工具。") }
    let process = Process()
    process.executableURL = python
    process.arguments = ["-I", "-B", script.path]
    let input = Pipe(), output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    var environment = ProcessInfo.processInfo.environment
    // Interpreter isolation; proxy discovery still sees the original process environment.
    for key in Array(environment.keys) where key.hasPrefix("PYTHON") { environment.removeValue(forKey: key) }
    process.environment = environment
    let request: [String: Any] = ["operation": operation, "app": app?.path ?? "/Applications/Multica.app", "config": config(settings)]
    try process.run()
    try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: request))
    try input.fileHandleForWriting.close()
    let deadline = Date().addingTimeInterval(operation == "launch" ? 45 : 20)
    while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
    if process.isRunning {
      // Only our diagnostic adapter is cancelled, never Multica/Daemon/Runtime.
      process.terminate()
      throw HelperError.invalid("启动检查超时，未停止 Multica 或 Daemon。请查看菜单栏状态。")
    }
    process.waitUntilExit()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    guard data.count < 65536, let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { throw HelperError.invalid("启动核心未返回可识别的状态，请重新安装本工具。") }
    guard result["ok"] as? Bool == true else {
      throw HelperError.invalid(result["message"] as? String ?? "代理检查未完成。")
    }
    return result
  }
  static func policy(_ settings: Settings, app: URL?) throws -> Policy {
    let result = try run("describe", settings: settings, app: app)
    guard let env = result["expected"] as? [String: String] else { throw HelperError.invalid("代理策略不可读。") }
    var proxies: [String: ProxyEndpoint] = [:]
    for key in ["http_proxy", "https_proxy", "all_proxy"] {
      if let value = env[key] { proxies[key] = try ProxyEndpoint(value) }
    }
    return Policy(proxies: proxies, bypass: (env["no_proxy"] ?? "").split(separator: ",").map(String.init),
                  source: "已验证的代理策略核心 · " + (result["source"] as? String ?? "自动识别"), warning: nil)
  }
  /// One-time local migration; never writes to the old launcher or its configuration.
  static func simplifiedSettings(_ disk: Store) -> Settings {
    var settings = disk.load()
    let marker = disk.root.appendingPathComponent("simplified-build4")
    guard !FileManager.default.fileExists(atPath: marker.path), disk.loadWarning == nil else { return settings }
    let old = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MulticaNetwork/network-settings.json")
    if let data = try? Data(contentsOf: old), data.count < 65536,
       let cfg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
      settings.mode = ProxyMode(rawValue: cfg["mode"] as? String ?? "auto") ?? .auto
      settings.requireProxy = cfg["require_proxy"] as? Bool ?? false
      settings.extraBypass = cfg["extra_no_proxy"] as? String ?? ""
      settings.httpProxy = cfg["http_proxy"] as? String ?? ""
      settings.httpsProxy = cfg["https_proxy"] as? String ?? ""
      settings.socksProxy = cfg["all_proxy"] as? String ?? ""
    }
    settings.networkProbes = false
    settings.taskMetadata = false
    do {
      try disk.save(settings)
      try Data("4\n".utf8).write(to: marker, options: .atomic)
    } catch {
      // Keep session defaults usable; persistence failure is visible through settings/status.
    }
    return settings
  }
}
#endif
