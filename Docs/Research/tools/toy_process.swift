import Foundation
let info = Bundle.main.infoDictionary ?? [:]
let output = info["MPHResearchOutput"] as! String
let args = CommandLine.arguments
let role = args.count > 1 ? args[1] : "desktop"
let env = ProcessInfo.processInfo.environment
let event: [String: Any] = ["role": role, "pid": ProcessInfo.processInfo.processIdentifier,
 "scopeMarkerPresent": env["MPH_RESEARCH_SCOPE"] != nil,
 "scopeMarkerMatches": env["MPH_RESEARCH_SCOPE"] == "isolated-proxy-policy",
 "proxyMarkerMatches": env["HTTPS_PROXY"] == "http://127.0.0.1:45678",
 "plistMarkerMatches": env["MPH_RESEARCH_PLIST"] == "only-this-toy-app"]
let line = try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) + Data([10])
if !FileManager.default.fileExists(atPath: output) { FileManager.default.createFile(atPath: output, contents: nil) }
let file = try FileHandle(forWritingTo: URL(fileURLWithPath: output))
try file.seekToEnd(); try file.write(contentsOf: line); try file.close()
if role != "runtime" {
 let child = Process(); child.executableURL = URL(fileURLWithPath: args[0]); child.arguments = [role == "desktop" ? "daemon" : "runtime"]
 try child.run(); child.waitUntilExit()
}
