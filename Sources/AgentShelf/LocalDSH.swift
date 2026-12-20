import Foundation
import Darwin

/// Local DSH web launches should not start another server over a live one.
/// SSH forwarding and user-specified ports are handled separately.
enum LocalDSH {
    enum Route: Equatable { case configured, existing, automatic }
    static let url = URL(string: "http://127.0.0.1:3080/")!

    static func route(for agent: Agent, model: ModelEntry?, installation: Detection?) async -> Route {
        guard !agent.arguments.contains(where: { $0 == "--port" || $0.hasPrefix("--port=") }),
              !portAvailable() else { return .configured }
        guard agent.binary == "dsh", model == nil, agent.directory.isEmpty, agent.arguments.isEmpty,
              let path = installation?.path else { return .automatic }

        // Only reuse a listener owned by this user and bound to loopback.
        let sockets = await ProcessRunner.run(executable: "/usr/sbin/lsof",
            arguments: ["-nP", "-a", "-u", String(getuid()), "-iTCP:3080", "-sTCP:LISTEN", "-Fpn"], timeout: 2)
        guard sockets.status == 0, let pid = listenerPID(sockets.output) else { return .automatic }
        let process = await ProcessRunner.run(executable: "/bin/ps",
            arguments: ["-p", pid, "-ww", "-o", "command="], timeout: 2)
        guard process.status == 0, matchesDefaultServer(process.output, installationPath: path) else {
            return .automatic
        }
        let cwd = await ProcessRunner.run(executable: "/usr/sbin/lsof",
            arguments: ["-a", "-p", pid, "-d", "cwd", "-Fn"], timeout: 2)
        guard cwd.status == 0, cwd.output.components(separatedBy: "\n").contains("n" + NSHomeDirectory()) else {
            return .automatic
        }
        return .existing
    }

    static func listenerPID(_ output: String) -> String? {
        var pid: String?
        for line in output.split(separator: "\n") {
            if line.hasPrefix("p") { pid = Int32(line.dropFirst()).flatMap { $0 > 0 ? String($0) : nil } }
            if line == "n127.0.0.1:3080" { return pid }
        }
        return nil
    }

    static func matchesDefaultServer(_ command: String, installationPath: String) -> Bool {
        var args = command.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if let first = args.first, (first as NSString).lastPathComponent == "node" { args.removeFirst() }
        guard args.count >= 2, args[1] == "web", args[0].hasPrefix("/"),
              URL(fileURLWithPath: args[0]).resolvingSymlinksInPath() ==
                URL(fileURLWithPath: installationPath).resolvingSymlinksInPath() else { return false }
        args.removeFirst(2)
        while let flag = args.first {
            switch flag {
            case "--no-open", "--port=3080", "--host=127.0.0.1": args.removeFirst()
            case "--port", "--host":
                guard args.count >= 2, args[1] == (flag == "--port" ? "3080" : "127.0.0.1") else { return false }
                args.removeFirst(2)
            default: return false
            }
        }
        return true
    }

    private static func portAvailable() -> Bool {
        let socketFD = socket(AF_INET, SOCK_STREAM, 0)
        guard socketFD >= 0 else { return false }
        defer { close(socketFD) }
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = UInt16(3080).bigEndian
        local.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }
}
