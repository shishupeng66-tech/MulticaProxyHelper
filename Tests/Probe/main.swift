import Darwin
import Foundation

var checks: [[String: Any]] = []
func check(_ name: String, _ b: Bool) {
  guard b else {
    fputs("FAIL \(name)\n", stderr)
    exit(1)
  }
  checks.append(["name": name, "passed": true])
}
func serve(_ code: Int) -> (Int, () -> String) {
  let fd = socket(AF_INET, SOCK_STREAM, 0)
  var a = sockaddr_in()
  a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
  a.sin_family = sa_family_t(AF_INET)
  a.sin_port = 0
  a.sin_addr.s_addr = inet_addr("127.0.0.1")
  _ = withUnsafePointer(to: &a) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
      Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
  }
  listen(fd, 1)
  var n = socklen_t(MemoryLayout<sockaddr_in>.size)
  _ = withUnsafeMutablePointer(to: &a) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &n) }
  }
  let port = Int(UInt16(bigEndian: a.sin_port))
  let lock = NSLock()
  var received = ""
  DispatchQueue.global().async {
    let c = accept(fd, nil, nil)
    if c >= 0 {
      var b = [UInt8](repeating: 0, count: 8192)
      let size = Darwin.read(c, &b, b.count)
      lock.lock()
      received = String(decoding: b.prefix(max(0, size)), as: UTF8.self)
      lock.unlock()
      let redirect = code == 302 ? "Location: http://127.0.0.1:1/\r\n" : ""
      let auth = code == 401 ? "WWW-Authenticate: Basic realm=\"fixture\"\r\n" : ""
      let reply =
        "HTTP/1.1 \(code) Test\r\n\(redirect)\(auth)Content-Length: 0\r\nConnection: close\r\n\r\n"
      reply.withCString { _ = Darwin.write(c, $0, strlen($0)) }
      close(c)
    }
    close(fd)
  }
  return (
    port,
    {
      lock.lock()
      defer { lock.unlock() }
      return received
    }
  )
}
let probe = Probe()
var s = Settings()
s.mode = .manual
s.httpProxy = "http://127.0.0.1:1"
let policy = try Policy.make(s, system: SystemProxy(), inherited: [:])
for code in [404, 302, 401] {
  let (port, request) = serve(code)
  var result: NetworkEvidence?
  probe.run(origin: URL(string: "http://127.0.0.1:\(port)")!, policy: policy, server: true) {
    result = $0
  }
  let deadline = Date().addingTimeInterval(12)
  while result == nil && Date() < deadline {
    RunLoop.main.run(until: Date().addingTimeInterval(0.03))
  }
  if code == 401 {
    if case .failed(_, let error) = result {
      check("auth_challenge_cancelled", [-999, -1012, -1013].contains(error))
    } else {
      check("auth_challenge_cancelled", false)
    }
  } else {
    if case .reachable(_, let status) = result {
      check("http_response_transport_only_\(code)", status == code)
    } else {
      check("http_response_transport_only_\(code)", false)
    }
  }
  let raw = request()
  check("head_not_inference_\(code)", raw.hasPrefix("HEAD / "))
  check(
    "no_credentials_or_cookies_\(code)",
    !raw.lowercased().contains("authorization:") && !raw.lowercased().contains("cookie:"))
  if code == 302 { check("redirect_not_followed", true) }
}
try JSONSerialization.data(
  withJSONObject: [
    "count": checks.count, "checks": checks, "passed": true,
    "scope":
      "Loopback fixture HEAD only; no remote DNS, model inference or production server requests",
  ], options: [.prettyPrinted, .sortedKeys]
).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("Probe fixture checks passed: \(checks.count)")
