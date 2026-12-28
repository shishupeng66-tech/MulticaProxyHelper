import Darwin
import Foundation

if CommandLine.arguments.contains("--fixture-child") {
  Thread.sleep(forTimeInterval: 15)
  exit(0)
}
var results: [[String: Any]] = []
func check(_ n: String, _ value: Bool) {
  guard value else {
    fputs("FAIL \(n)\n", stderr)
    exit(1)
  }
  results.append(["name": n, "passed": true])
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent(
  "mph-native-tests-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let child = Process()
child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
child.arguments = [
  "daemon", "start", "--server-url", "http://argument.example.invalid:3100", "--fixture-child",
]
child.environment = [
  "HTTP_PROXY": "http://127.0.0.1:41112", "NO_PROXY": "localhost,127.0.0.1",
  "ALL_PROXY": "socks5://fixture-user:placeholder@127.0.0.1:41112",
]
try child.run()
defer {
  if child.isRunning {
    child.terminate()
    child.waitUntilExit()
  }
}
Thread.sleep(forTimeInterval: 0.08)
let args = selectedArguments(child.processIdentifier)
check("own_child_environment_read", args?.proxy?["HTTP_PROXY"] == "http://127.0.0.1:41112")
check("only_proxy_keys_retained", args?.proxy?.keys.allSatisfy { Policy.keys.contains($0) } == true)
check(
  "only_lifecycle_arguments_retained",
  args?.args == ["daemon", "start"] && args?.daemonStart == true)
check("bounded_ps_parse", samples().contains { $0.pid == child.processIdentifier })
let lock = root.appendingPathComponent("fixture.lock").path
let first = open(lock, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
let second = open(lock, O_RDWR)
defer {
  close(first)
  close(second)
}
check("first_instance_lock", flock(first, LOCK_EX | LOCK_NB) == 0)
check("duplicate_instance_blocked", flock(second, LOCK_EX | LOCK_NB) != 0)
flock(first, LOCK_UN)
check("lock_recovers_after_exit", flock(second, LOCK_EX | LOCK_NB) == 0)
let store = Store(root: root.appendingPathComponent("ToolData"))
var setting = Settings()
setting.mode = .direct
try store.save(setting)
check("settings_roundtrip", store.load() == setting)
store.log(.started)
let dir = root.appendingPathComponent("ToolData/Diagnostics")
let file = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
  .first!
let text = try String(contentsOf: file, encoding: .utf8)
check(
  "closed_vocabulary_log",
  text.contains("started") && !text.contains("HTTP_PROXY") && !text.contains("41112"))
let old = dir.appendingPathComponent("old.jsonl")
try Data("old".utf8).write(to: old)
try FileManager.default.setAttributes(
  [.modificationDate: Date().addingTimeInterval(-9 * 86400)], ofItemAtPath: old.path)
store.log(.stopped)
check("log_retention", !FileManager.default.fileExists(atPath: old.path))
// Fake .app paths exercise generic discovery without inspecting or launching a real Multica.
let app = root.appendingPathComponent("Multica.app")
let contents = app.appendingPathComponent("Contents")
try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
try PropertyListSerialization.data(
  fromPropertyList: ["CFBundleIdentifier": "ai.multica.desktop", "CFBundleExecutable": "Multica"],
  format: .xml, options: 0
).write(to: contents.appendingPathComponent("Info.plist"))
var s = Settings()
s.multicaPath = app.path
check("fixture_app_discovery", discoverMultica(s)?.path == app.path)
let models = inspect(
  app,
  [
    ProcSample(
      pid: 1_234_567, parent: 1, started: "fixture",
      path: contents.appendingPathComponent("Resources/bin/multica").path)
  ])
check(
  "unreadable_daemon_environment_unknown",
  models.first?.proxy == nil && models.first?.role == .daemon)
var addr = sockaddr_in()
addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
addr.sin_family = sa_family_t(AF_INET)
addr.sin_port = 0
addr.sin_addr.s_addr = inet_addr("127.0.0.1")
let sock = socket(AF_INET, SOCK_STREAM, 0)
guard sock >= 0 else { fatalError("fixture socket") }
let bound = withUnsafePointer(to: &addr) {
  $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
    Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
  }
}
check("fixture_local_bind", bound == 0 && listen(sock, 4) == 0)
var len = socklen_t(MemoryLayout<sockaddr_in>.size)
_ = withUnsafeMutablePointer(to: &addr) {
  $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(sock, $0, &len) }
}
let port = Int(UInt16(bigEndian: addr.sin_port))
check("tcp_port_open", tcpReady(try ProxyEndpoint("http://127.0.0.1:\(port)")))
close(sock)
check("tcp_port_disconnected", !tcpReady(try ProxyEndpoint("http://127.0.0.1:\(port)")))
check("lock_not_inherited_by_children", fcntl(first, F_GETFD) & FD_CLOEXEC != 0)
check(
  "server_origin_argument_whitelist", args?.serverOrigin == "http://argument.example.invalid:3100")
let envChild = Process()
envChild.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
envChild.arguments = ["daemon", "start", "--fixture-child"]
envChild.environment = ["MULTICA_SERVER_URL": "https://environment.example.invalid"]
try envChild.run()
defer {
  if envChild.isRunning {
    envChild.terminate()
    envChild.waitUntilExit()
  }
}
Thread.sleep(forTimeInterval: 0.08)
let envMetadata = selectedArguments(envChild.processIdentifier)
check(
  "server_origin_environment_whitelist",
  envMetadata?.serverOrigin == "https://environment.example.invalid")
check(
  "server_metadata_not_proxy_field",
  envMetadata?.proxy?.keys.contains("MULTICA_SERVER_URL") == false)

check(
  "credential_proxy_value_not_retained",
  args?.proxy?["ALL_PROXY"] == "[credential-bearing proxy omitted]")
let result: [String: Any] = [
  "count": results.count, "checks": results, "passed": true,
  "scope":
    "Only own experimental sleep child and temporary filesystem; no app/service launch, credentials or model calls",
]
try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(
  to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("Native adapter checks passed: \(results.count)")
