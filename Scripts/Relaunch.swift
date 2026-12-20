import AppKit

// Never quit another installation, force termination, or start a previously closed app.
let executable = CommandLine.arguments[1]
guard let pid = Int32(CommandLine.arguments[2]), let running = NSRunningApplication(processIdentifier: pid),
      running.bundleIdentifier == "local.AgentShelf" else { exit(0) }
let deadline = Date().addingTimeInterval(4)
DistributedNotificationCenter.default().postNotificationName(
    .init("local.AgentShelf.packageReady"), object: executable,
    userInfo: ["pid": pid, "deadline": deadline.timeIntervalSince1970], deliverImmediately: true)
while !running.isTerminated && Date() < deadline.addingTimeInterval(1) {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
guard running.isTerminated else {
    print("已跳过重启。请在完成编辑或维护任务后重新打开 AgentShelf。")
    exit(0)
}
let app = URL(fileURLWithPath: executable).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let open = Process()
open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
open.arguments = ["-g", app.path]
try open.run()
open.waitUntilExit()
exit(open.terminationStatus)
