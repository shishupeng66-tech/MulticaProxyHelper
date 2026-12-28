import Foundation

public final class InstallerEngine {
  public let applications: URL
  public let data: URL
  public let expectedID: String
  public var destination: URL {
    applications.appendingPathComponent("Multica Proxy Helper.app", isDirectory: true)
  }
  public init(applications: URL, data: URL, expectedID: String = "org.multicaproxyhelper.mac") {
    self.applications = applications
    self.data = data
    self.expectedID = expectedID
  }
  public func identifier(_ u: URL) -> String? {
    guard let d = try? Data(contentsOf: u.appendingPathComponent("Contents/Info.plist")),
      let p = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any]
    else { return nil }
    return p["CFBundleIdentifier"] as? String
  }
  private func checkRoot(_ u: URL) throws {
    if let a = try? FileManager.default.attributesOfItem(atPath: u.path),
      a[.type] as? FileAttributeType == .typeSymbolicLink
    {
      throw HelperError.invalid("安装目录是符号链接；请使用真实的用户目录。")
    }
  }
  public func install(source: URL, running: Bool, validate: (URL) throws -> Void) throws {
    let fm = FileManager.default
    try checkRoot(applications)
    try checkRoot(data)
    try checkRoot(destination)
    try checkRoot(data.appendingPathComponent("AppBackups"))
    try checkRoot(source)
    let exists = fm.fileExists(atPath: destination.path)
    try InstallerRules.validate(
      sourceID: identifier(source), targetID: identifier(destination), targetExists: exists,
      running: running, expected: expectedID)
    try validate(source)
    try fm.createDirectory(at: applications, withIntermediateDirectories: true)
    try fm.createDirectory(
      at: data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let stage = applications.appendingPathComponent(".mph-staging-\(UUID().uuidString).app")
    try fm.copyItem(at: source, to: stage)
    defer { try? fm.removeItem(at: stage) }
    try validate(stage)
    var backup: URL?
    if exists {
      let b = data.appendingPathComponent(
        "AppBackups/\(Int64(Date().timeIntervalSince1970*1_000_000))-\(UUID().uuidString)",
        isDirectory: true)
      try fm.createDirectory(
        at: b, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let cfg = data.appendingPathComponent("settings.json")
      if fm.fileExists(atPath: cfg.path) {
        try fm.copyItem(at: cfg, to: b.appendingPathComponent("settings.json"))
      }
      backup = b.appendingPathComponent("Multica Proxy Helper.app")
      try fm.moveItem(at: destination, to: backup!)
    }
    do { try fm.moveItem(at: stage, to: destination) } catch {
      if let b = backup { try? fm.moveItem(at: b, to: destination) }
      throw error
    }
  }
  public func backups() -> [URL] {
    let root = data.appendingPathComponent("AppBackups")
    return
      ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))
      ?? []).sorted { $0.lastPathComponent > $1.lastPathComponent }.filter {
        identifier($0.appendingPathComponent("Multica Proxy Helper.app")) == expectedID
      }
  }
  public func rollback(running: Bool, validate: (URL) throws -> Void) throws {
    guard let b = backups().first else { throw HelperError.invalid("没有本工具的可回滚备份。") }
    let source = b.appendingPathComponent("Multica Proxy Helper.app")
    try install(source: source, running: running, validate: validate)
    if let d = try? Data(contentsOf: b.appendingPathComponent("settings.json")) {
      try d.write(to: data.appendingPathComponent("settings.json"), options: .atomic)
    }
  }
  public func uninstall(running: Bool) throws {
    guard !running else { throw HelperError.invalid("请先退出 Proxy Helper 自身；不用退出 Multica。") }
    try checkRoot(applications)
    try checkRoot(destination)
    guard identifier(destination) == expectedID else {
      throw HelperError.invalid("没有本工具的安装，或目标身份不符。")
    }
    try FileManager.default.removeItem(at: destination)
    // Intentionally keep settings, backups and bounded diagnostics. Never remove Multica files.
  }
}
