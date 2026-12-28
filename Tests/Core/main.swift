import Foundation

var checks: [[String: Any]] = []
func check(_ name: String, _ value: Bool) {
  if !value {
    fputs("FAIL: \(name)\n", stderr)
    exit(1)
  }
  checks.append(["name": name, "passed": true])
}
func rejects(_ name: String, _ body: () throws -> Void) {
  do {
    try body()
    check(name, false)
  } catch { check(name, true) }
}
func proxy(_ mode: ProxyMode = .auto) -> Settings {
  var s = Settings()
  s.mode = mode
  return s
}
let clean: [String: String] = [
  "PATH": "/usr/bin", "NO_PROXY": "team.internal", "UNRELATED_PROXY_OPTION": "keep",
]
for port in [1024, 41011, 41997, 65535] {
  var s = proxy(.manual)
  s.httpProxy = "http://127.0.0.1:\(port)"
  let p = try Policy.make(s, system: SystemProxy(), inherited: clean)
  check("manual_port_\(port)", p.proxies["https_proxy"]?.port == port)
}
let system = SystemProxy(
  http: "http://127.0.0.1:41011", https: "http://127.0.0.1:41011", socks: "socks5://127.0.0.1:41012"
)
let policy = try Policy.make(proxy(), system: system, inherited: clean)
check(
  "system_over_stale_env",
  try Policy.make(proxy(), system: system, inherited: ["http_proxy": "http://127.0.0.1:49999"])
    .proxies["http_proxy"]?.port == 41011)
check("unrelated_env_preserved", policy.environment(clean)["UNRELATED_PROXY_OPTION"] == "keep")
check("inherited_no_proxy_merged", policy.bypass.contains("team.internal"))
check("standard_upper_lower", policy.expected["http_proxy"] == policy.expected["HTTP_PROXY"])
let direct = try Policy.make(
  proxy(.direct), system: system, inherited: ["http_proxy": "http://127.0.0.1:41011"])
check(
  "explicit_direct_clears_proxy",
  direct.proxies.isEmpty && direct.environment(["HTTP_PROXY": "old"])["HTTP_PROXY"] == nil)
check(
  "no_proxy_auto_ambiguous_warning",
  try Policy.make(proxy(), system: SystemProxy(), inherited: [:]).warning != nil)
var required = Settings()
required.requireProxy = true
rejects("required_missing") { _ = try Policy.make(required, system: SystemProxy(), inherited: [:]) }
rejects("pac_only") {
  _ = try Policy.make(Settings(), system: SystemProxy(pac: true), inherited: [:])
}
rejects("manual_empty") {
  _ = try Policy.make(proxy(.manual), system: SystemProxy(), inherited: [:])
}
for invalid in [
  "http://user:placeholder@localhost:41011", "file:///tmp/example", "http://localhost:0",
  "http://localhost:65536", "http://localhost:41011?token=placeholder",
  "http://localhost:41011/path",
] { rejects("invalid_endpoint_\(checks.count)") { _ = try ProxyEndpoint(invalid) } }
check("ipv6_endpoint", try ProxyEndpoint("http://[::1]:41011").url == "http://[::1]:41011")
check("socks5h", try ProxyEndpoint("socks5h://localhost:41011").scheme == "socks5h")
var specific = Settings()
specific.serverOrigin = "http://server.example.invalid:3000"
specific.extraBypass = "extra.internal,.ts.net"
let sp = try Policy.make(specific, system: system, inherited: [:])
check("explicit_server_host_added", sp.bypass.contains("server.example.invalid"))
check("bypass_deduplicated", sp.bypass.filter { $0 == ".ts.net" }.count == 1)
rejects("origin_credential") {
  _ = try Policy.origin("https://user:placeholder@host.example.invalid", server: false)
}
rejects("model_plain_http_rejected") {
  _ = try Policy.origin("http://host.example.invalid", server: false)
}
func proc(
  _ role: Role, _ pid: Int32 = 11, _ env: [String: String]? = policy.expected,
  _ started: String = "t1"
) -> ProcessInfoRecord {
  ProcessInfoRecord(
    pid: pid, parent: 1, started: started, path: "/fixture/\(role.rawValue)", role: role, proxy: env
  )
}
let app = proc(.app)
let daemon = proc(.daemon, 12)
let runtime = proc(.runtime, 13)
check("match_process", matchEnvironment(daemon, policy) == .yes)
check("unknown_environment", matchEnvironment(proc(.daemon, 12, nil), policy) == .unknown)
check("mismatch_environment", matchEnvironment(proc(.daemon, 12, [:]), policy) == .no)
check("confirm_empty_false", !Launcher.confirmed(policy, processes: []))
check("confirm_only_app_false", !Launcher.confirmed(policy, processes: [app]))
check("confirm_only_daemon_false", !Launcher.confirmed(policy, processes: [daemon]))
check("confirm_both_true", Launcher.confirmed(policy, processes: [app, daemon, runtime]))
check(
  "start_when_absent", Launcher.preflight(policy: policy, processes: [], portReady: true) == .start)
check(
  "reuse_running",
  Launcher.preflight(policy: policy, processes: [app, daemon], portReady: true) == .reuse)
if case .blocked = Launcher.preflight(
  policy: policy, processes: [app, proc(.daemon, 12, [:])], portReady: true)
{
  check("block_stale_env", true)
} else {
  check("block_stale_env", false)
}
if case .blocked = Launcher.preflight(policy: policy, processes: [], portReady: false) {
  check("block_port_closed", true)
} else {
  check("block_port_closed", false)
}
check(
  "argv_no_shell_interpolation",
  Launcher.openArguments(app: "/fixture/应用 with spaces.app", policy: policy)[1]
    == "/fixture/应用 with spaces.app")
var tracker = ReplacementTracker()
check("initial_not_replacement", !tracker.update([daemon]))
check("unchanged_pid", !tracker.update([daemon]))
check("new_pid", tracker.update([proc(.daemon, 14)]))
check("pid_reuse_started_changed", tracker.update([proc(.daemon, 14, policy.expected, "t2")]))
let allFaults = Doctor.diagnose(
  policy: policy, policyError: nil, processes: [proc(.daemon, 12, [:])], portReady: false,
  proxyAppMissing: true, changed: true, server: .failed(Date(), -1004),
  model: .failed(Date(), -1200), verifiedProviderFault: .authentication)
for f in [
  Fault.proxyAppNotRunning, .proxyUnavailable, .proxyChanged, .environmentMismatch,
  .serverUnreachable, .modelNetworkUnreachable, .modelAuthentication,
] { check("doctor_\(f.rawValue)", allFaults.contains { $0.code == f }) }
check(
  "quota_structured_only",
  Doctor.diagnose(
    policy: policy, policyError: nil, processes: [daemon], portReady: true, proxyAppMissing: false,
    changed: false, server: .notTested, model: .notTested, verifiedProviderFault: .quota
  ).contains { $0.code == .modelQuota })
let unknowns = Doctor.diagnose(
  policy: nil, policyError: "unknown", processes: [], portReady: nil, proxyAppMissing: false,
  changed: false, server: .notTested, model: .notTested)
check(
  "insufficient_evidence",
  unknowns.contains { $0.code == .insufficientEvidence }
    && unknowns.contains { $0.code == .daemonMissing })
check(
  "no_auth_inference_from_network",
  !unknowns.contains { $0.code == .modelAuthentication || $0.code == .modelQuota })
check(
  "metadata_complete",
  MetadataEvent.parse(
    "12:30:00.001 INF task completed component=daemon task=fixture status=completed", now: Date())?
    .status == "completed")
check(
  "metadata_content_ignored",
  MetadataEvent.parse(
    "12:30:00.001 INF codex agent message received content=fixture status=completed", now: Date())
    == nil)
check("private_ipv4_bypass", policy.shouldBypass("192.168.77.44"))
check("tailscale_domain_bypass", policy.shouldBypass("host.example.ts.net"))
check("suffix_boundary", !policy.shouldBypass("notts.net"))
check("public_proxy_route", !policy.shouldBypass("public.example.invalid"))
check("ipv6_bypass", policy.shouldBypass("::1"))
check(
  "unsupported_probe_not_model_failure",
  Doctor.diagnose(
    policy: policy, policyError: nil, processes: [daemon], portReady: true, proxyAppMissing: false,
    changed: false, server: .notTested, model: .failed(Date(), -20001)
  ).contains { $0.code == .insufficientEvidence })
check(
  "generic_proxy_software_one",
  proxySoftwareLabel(path: "/fixture/Proxy One.app/Contents/MacOS/core") == "Proxy One")
check(
  "generic_proxy_software_two",
  proxySoftwareLabel(path: "/fixture/Another Proxy.app/Contents/MacOS/worker") == "Another Proxy")
check(
  "ansi_metadata",
  MetadataEvent.parse(
    "\u{001B}[32m12:30:00.001 INF task completed component=daemon status=completed\u{001B}[0m",
    now: Date())?.status == "completed")
check(
  "byte_metadata_complete",
  MetadataEvent.parseData(
    Data("12:30:00.001 INF task completed component=daemon status=completed".utf8), now: Date())?
    .status == "completed")
check(
  "byte_metadata_output_ignored",
  MetadataEvent.parseData(
    Data("12:30:00.001 INF codex agent message received content=fixture status=completed".utf8),
    now: Date()) == nil)
let autoAbsent = try Policy.make(Settings(), system: SystemProxy(), inherited: [:])
if case .blocked = Launcher.preflight(policy: autoAbsent, processes: [], portReady: nil) {
  check("auto_missing_requires_explicit_direct", true)
} else {
  check("auto_missing_requires_explicit_direct", false)
}
check(
  "explicit_direct_start_allowed",
  Launcher.preflight(policy: direct, processes: [], portReady: nil) == .start)
check(
  "auth_challenge_not_model_auth_inference",
  Doctor.diagnose(
    policy: policy, policyError: nil, processes: [daemon], portReady: true, proxyAppMissing: false,
    changed: false, server: .failed(Date(), -999), model: .failed(Date(), -999)
  ).allSatisfy { $0.code == .insufficientEvidence })
// Real filesystem operations are restricted to an automatically generated fixture root.
let root = FileManager.default.temporaryDirectory.appendingPathComponent(
  "mph-core-tests-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
func bundle(_ name: String, _ version: String, _ id: String = "org.multicaproxyhelper.mac") throws
  -> URL
{
  let u = root.appendingPathComponent(name + ".app")
  try FileManager.default.createDirectory(
    at: u.appendingPathComponent("Contents"), withIntermediateDirectories: true)
  try PropertyListSerialization.data(
    fromPropertyList: ["CFBundleIdentifier": id, "CFBundleShortVersionString": version],
    format: .xml, options: 0
  ).write(to: u.appendingPathComponent("Contents/Info.plist"))
  try Data(version.utf8).write(to: u.appendingPathComponent("payload"))
  return u
}
let v1 = try bundle("source1", "1")
let v2 = try bundle("source2", "2")
let bad = try bundle("bad", "3", "different.app")
let engine = InstallerEngine(
  applications: root.appendingPathComponent("Apps"), data: root.appendingPathComponent("Data"))
let validate: (URL) throws -> Void = { u in
  guard FileManager.default.fileExists(atPath: u.appendingPathComponent("payload").path) else {
    throw HelperError.invalid("fixture invalid")
  }
}
try engine.install(source: v1, running: false, validate: validate)
check(
  "install_fixture",
  try String(contentsOf: engine.destination.appendingPathComponent("payload"), encoding: .utf8)
    == "1")
rejects("upgrade_while_running") {
  try engine.install(source: v2, running: true, validate: validate)
}
rejects("reject_other_bundle") {
  try engine.install(source: bad, running: false, validate: validate)
}
let configFile = engine.data.appendingPathComponent("settings.json")
try Data("fixture-config-before".utf8).write(to: configFile)
try engine.install(source: v2, running: false, validate: validate)
check(
  "upgrade_fixture",
  try String(contentsOf: engine.destination.appendingPathComponent("payload"), encoding: .utf8)
    == "2")
check("backup_created", engine.backups().count == 1)
try Data("fixture-config-after".utf8).write(to: configFile)
try engine.rollback(running: false, validate: validate)
check(
  "rollback_settings",
  try String(contentsOf: configFile, encoding: .utf8) == "fixture-config-before")
check(
  "rollback_fixture",
  try String(contentsOf: engine.destination.appendingPathComponent("payload"), encoding: .utf8)
    == "1")
rejects("failed_validation_preserves_target") {
  try engine.install(
    source: v2, running: false, validate: { _ in throw HelperError.invalid("fixture failure") })
}
check(
  "target_preserved_after_failure",
  try String(contentsOf: engine.destination.appendingPathComponent("payload"), encoding: .utf8)
    == "1")
rejects("uninstall_while_running") { try engine.uninstall(running: true) }
let unrelated = root.appendingPathComponent("unrelated")
try Data("keep".utf8).write(to: unrelated)
try engine.uninstall(running: false)
check(
  "uninstall_only_own_bundle",
  !FileManager.default.fileExists(atPath: engine.destination.path)
    && FileManager.default.fileExists(atPath: unrelated.path))
check("uninstall_preserves_backups", !engine.backups().isEmpty)
let symbolic = root.appendingPathComponent("linked-apps")
try FileManager.default.createSymbolicLink(at: symbolic, withDestinationURL: engine.applications)
let linked = InstallerEngine(applications: symbolic, data: root.appendingPathComponent("OtherData"))
rejects("reject_symlink_install_root") {
  try linked.install(source: v1, running: false, validate: validate)
}
let output = CommandLine.arguments.dropFirst().first ?? "/dev/stdout"
try JSONSerialization.data(
  withJSONObject: [
    "checks": checks, "count": checks.count, "passed": true,
    "scope": "Isolated policy/diagnosis/installer fixtures; no Multica or model calls",
  ], options: [.prettyPrinted, .sortedKeys]
).write(to: URL(fileURLWithPath: output))
print("Core checks passed: \(checks.count)")
