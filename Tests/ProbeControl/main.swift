import Foundation

var checks: [[String: Any]] = []
func check(_ name: String, _ condition: Bool) {
  guard condition else {
    fputs("FAIL \(name)\n", stderr)
    exit(1)
  }
  checks.append(["name": name, "passed": true])
}
let t = Date(timeIntervalSince1970: 2_000_000)
var empty = Settings()
empty.networkProbes = true
var scheduler = ProbeScheduler()
var runs = 0
for i in 0..<10_000 {
  let d = scheduler.decide(
    settings: empty, policyAvailable: true, automatic: true,
    now: t.addingTimeInterval(Double(i) * 30))
  if case .run = d { runs += 1 }
  guard d == .paused(.emptyTargets) else {
    check("empty_stays_paused", false)
    exit(1)
  }
}
check("ten_thousand_empty_ticks_zero_requests", runs == 0 && scheduler.paused == .emptyTargets)
var valid = empty
valid.serverOrigin = "https://server.example.invalid:3000"
let first = scheduler.decide(settings: valid, policyAvailable: true, automatic: true, now: t)
guard case .run(let run) = first else { fatalError("expected valid run") }
check("empty_to_valid_resumes", run.targets.count == 1 && run.targets[0].server)
check("empty_model_skipped", run.targets.allSatisfy { $0.server })
check(
  "inflight_reentrancy_guard",
  scheduler.decide(settings: valid, policyAvailable: true, automatic: true, now: t) == .waiting)
check("finish_current", scheduler.finish(run, settings: valid, failed: false, now: t))
check(
  "fast_completion_reentrant_tick_cooldown",
  scheduler.decide(settings: valid, policyAvailable: true, automatic: true, now: t) == .cooldown)
check(
  "before_minimum_interval_no_request",
  scheduler.decide(
    settings: valid, policyAvailable: true, automatic: true, now: t.addingTimeInterval(299))
    == .cooldown)
guard
  case .run(let next) = scheduler.decide(
    settings: valid, policyAvailable: true, automatic: true, now: t.addingTimeInterval(300))
else { fatalError("next cycle") }
scheduler.finish(next, settings: valid, failed: true, now: t.addingTimeInterval(300))
check(
  "failed_request_backoff",
  scheduler.decide(
    settings: valid, policyAvailable: true, automatic: true, now: t.addingTimeInterval(1199))
    == .cooldown)
check(
  "pause_unknown_policy",
  scheduler.decide(
    settings: valid, policyAvailable: false, automatic: true, now: t.addingTimeInterval(400))
    == .paused(.policyUnavailable))
guard
  case .run(let recovered) = scheduler.decide(
    settings: valid, policyAvailable: true, automatic: true, now: t.addingTimeInterval(401))
else { fatalError("policy recovery") }
check("policy_recovery_resumes_once", scheduler.isCurrent(recovered, settings: valid))
check(
  "no_second_recovery_run",
  scheduler.decide(
    settings: valid, policyAvailable: true, automatic: true, now: t.addingTimeInterval(401))
    == .waiting)
var invalid = valid
invalid.serverOrigin = "https://not-a-target.invalid/private?credential=fixture"
check(
  "invalid_target_pauses_without_request",
  scheduler.decide(settings: invalid, policyAvailable: true, automatic: true, now: t)
    == .paused(.invalidTarget))
check(
  "old_result_ignored_after_settings_change", !scheduler.isCurrent(recovered, settings: invalid))
check(
  "old_finish_cannot_restore_old_cooldown",
  !scheduler.finish(recovered, settings: invalid, failed: true, now: t))
guard
  case .run(let fresh) = scheduler.decide(
    settings: valid, policyAvailable: true, automatic: true, now: t)
else { fatalError("new valid settings") }
check("valid_settings_after_invalid_resumes", fresh.id != recovered.id)
check(
  "stale_duplicate_finish_ignored",
  !scheduler.finish(recovered, settings: valid, failed: false, now: t))
scheduler.finish(fresh, settings: valid, failed: false, now: t)
var disabled = valid
disabled.networkProbes = false
check(
  "disabled_auto_no_request",
  scheduler.decide(settings: disabled, policyAvailable: true, automatic: true, now: t) == .disabled)
if case .run = scheduler.decide(settings: disabled, policyAvailable: true, automatic: false, now: t)
{
  check("explicit_manual_allowed_when_auto_disabled", true)
} else {
  check("explicit_manual_allowed_when_auto_disabled", false)
}
var whitespace = empty
whitespace.serverOrigin = " \n "
whitespace.modelOrigin = "\t"
check(
  "whitespace_is_empty",
  ProbeScheduler.readiness(whitespace, policyAvailable: true)
    == .failure(ProbePauseError(.emptyTargets)))
var modelOnly = empty
modelOnly.modelOrigin = "https://model.example.invalid"
if case .success(let targets) = ProbeScheduler.readiness(modelOnly, policyAvailable: true) {
  check("model_only_single_target", targets.count == 1 && !targets[0].server)
} else {
  check("model_only_single_target", false)
}
var notices = NoticeLimiter(cooldown: 300)
var delivered = 0
for i in 0..<10_000 {
  if notices.shouldSend("probe.empty", now: t.addingTimeInterval(Double(i) * 30)) { delivered += 1 }
}
check("persistent_error_one_notification", delivered == 1)
var gate = NoticeLimiter(cooldown: 300)
check("no_initial_recovery_notification", !gate.shouldSend("", now: t))
check("first_problem_notification", gate.shouldSend("A", now: t))
check("changed_problem_cooled", !gate.shouldSend("B", now: t.addingTimeInterval(20)))
check("pending_change_sent_after_cooldown", gate.shouldSend("B", now: t.addingTimeInterval(300)))
check("recovery_cooled", !gate.shouldSend("", now: t.addingTimeInterval(350)))
check("single_recovery_after_cooldown", gate.shouldSend("", now: t.addingTimeInterval(600)))
check("stable_recovery_not_repeated", !gate.shouldSend("", now: t.addingTimeInterval(9999)))
let candidates = ServerDiscovery.candidates(
  configured: "http://manual.example.invalid:3000",
  environment: ["MULTICA_SERVER_URL": "https://env.example.invalid"],
  daemonOrigins: [
    "https://daemon.example.invalid", "https://env.example.invalid",
    "https://user:placeholder@bad.example.invalid", "https://bad.example.invalid/?token=fixture",
  ])
check("discovery_explicit_first", candidates.first?.source == "本机已保存设置")
check("discovery_safe_and_deduplicated", candidates.count == 3)
check(
  "discovery_no_guess_empty",
  ServerDiscovery.candidates(configured: "", environment: [:], daemonOrigins: []).isEmpty)
check(
  "discovery_rejects_path_credentials",
  ServerCandidate("https://bad.example.invalid/path", source: "test") == nil)
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try JSONSerialization.data(
  withJSONObject: [
    "count": checks.count, "checks": checks, "passed": true,
    "scope":
      "Pure scheduler and notification state transitions; no UI dialogs, network or production settings",
  ], options: [.prettyPrinted, .sortedKeys]
).write(to: out)
print("Probe-control regression checks passed: \(checks.count)")
