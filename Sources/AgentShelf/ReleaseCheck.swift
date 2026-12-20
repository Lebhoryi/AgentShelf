import Foundation

/// Only query the release channel used by the built-in updater. Never run a user
/// maintenance command, or send a configured executable path to a release service.
enum ReleaseCheck {
    static func script(for agent: Agent, installed: Detection) -> String? {
        guard agent.updateCommand.isEmpty, installed.version != "版本未知" else { return nil }
        switch installed.source {
        case .npm:
            guard let package = agent.kind.package else { return nil }
            return "npm view " + Shell.quote(package + "@latest") +
                " version --json --loglevel=error --fetch-retries=0 --fetch-timeout=5000"
        case .native where agent.kind == .antigravity:
            return #"""
            case "$(uname -s)" in Darwin) os=darwin;; Linux) os=linux;; *) exit 1;; esac
            case "$(uname -m)" in arm64|aarch64) arch=arm64;; x86_64|amd64) arch=amd64;; *) exit 1;; esac
            platform="${os}_${arch}"
            if [ "$os" = linux ] && [ -f "/lib/ld-musl-$(uname -m).so.1" ]; then platform="${platform}_musl"; fi
            curl -fsS --max-time 5 "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/$platform.json"
            """#
        case .brew where agent.kind == .codex && (installed.link + installed.path).contains("Caskroom/codex/"):
            return "curl -fsS --max-time 5 https://formulae.brew.sh/api/cask/codex.json"
        default: return nil
        }
    }

    static func version(from result: RunResult) -> String? {
        guard !result.timedOut, result.status == 0 else { return nil }
        let data = Data(result.output.utf8)
        struct Manifest: Decodable { let version: String }
        let decoder = JSONDecoder()
        let version = (try? decoder.decode(String.self, from: data)) ??
            (try? decoder.decode(Manifest.self, from: data))?.version
        guard let version, version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+(?:[-+][a-zA-Z0-9.+-]+)?$"#,
                                         options: .regularExpression) != nil else { return nil }
        return version
    }

    static func latest(for agent: Agent, on host: Computer, installed: Detection) async -> String? {
        guard let script = script(for: agent, installed: installed),
              let command = try? Shell.command(on: host, script: script),
              let result = await ProbeLimiter.shared.run(on: host.id, operation: {
                  await command.run(timeout: host.local ? 7 : 16)
              }) else { return nil }
        return version(from: result)
    }
}

struct UpdateConfirmation: Codable, Equatable {
    let installed: Detection
    let latest: Bool
    var checked = Date()

    func matches(_ found: Detection?, at time: Date = Date()) -> Bool {
        let age = time.timeIntervalSince(checked)
        return installed == found && age >= 0 && age < 24 * 3600
    }
}

extension LibraryFile {
    private var verificationURL: URL { directory.appendingPathComponent("verified-versions.json") }
    func readVerifiedVersions() -> [UUID: UpdateConfirmation] {
        guard let data = try? Data(contentsOf: verificationURL),
              let entries = try? JSONDecoder().decode([UUID: UpdateConfirmation].self, from: data) else { return [:] }
        return entries.filter { $0.value.latest && $0.value.matches($0.value.installed) }
    }

    func writeVerifiedVersions(_ entries: [UUID: UpdateConfirmation]) {
        let verified = entries.filter { $0.value.latest }
        guard !verified.isEmpty || FileManager.default.fileExists(atPath: verificationURL.path) else { return }
        // This cache is optional. A missing file simply requires another release check.
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(verified).write(to: verificationURL, options: .atomic)
    }
}
