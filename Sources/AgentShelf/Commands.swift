import Foundation

struct Invocation: Equatable {
    let executable: String
    let arguments: [String]
    var display: String { ([executable] + arguments).map(Shell.quote).joined(separator: " ") }
    func run(timeout: TimeInterval, maxOutputBytes: Int = 65_536) async -> RunResult {
        await ProcessRunner.run(executable: executable, arguments: arguments, timeout: timeout,
                               maxOutputBytes: maxOutputBytes)
    }
}

enum Shell {
    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }
    static func path(_ s: String) -> String {
        if s == "~" { return #""$HOME""# }
        if s.hasPrefix("~/") { return #""$HOME"/"# + quote(String(s.dropFirst(2))) }
        return quote(s)
    }
    static let setup = #"""
    export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:$HOME/.volta/bin:$HOME/.hermes/hermes-agent/venv/bin:/opt/homebrew/bin:/usr/local/bin:/opt/homebrew/opt/node/bin:/usr/local/opt/node/bin:$PATH"
    if [ -d "$HOME/.nvm/versions/node" ]; then
      for b in "$HOME"/.nvm/versions/node/*/bin; do
        [ ! -d "$b" ] || PATH="$PATH:$b"
      done
    fi
    # Prefer standalone installations. Some Macs only have the CLI bundled
    # in ChatGPT/Codex, with no symlink in a non-interactive SSH session.
    if ! command -v codex >/dev/null 2>&1; then
      for app in /Applications/ChatGPT.app /Applications/Codex.app "$HOME/Applications/ChatGPT.app" "$HOME/Applications/Codex.app"; do
        for cli in "$app/Contents/Resources/codex-cli/bin" "$app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS"; do
          if [ -x "$cli/codex" ]; then PATH="$PATH:$cli"; break 2; fi
        done
      done
    fi
    cd "$HOME" || exit 1
    """#
    static func command(on host: Computer, script: String, interactive: Bool = false, forward: Int? = nil, updating: Bool = false) throws -> Invocation {
        try host.validate()
        var body = setup + "\n" + script
        if host.local {
            return Invocation(executable: "/bin/sh", arguments: ["-c", body])
        }
        var args = ["-o", "ConnectTimeout=10", "-o", "ForwardAgent=no"]
        if let port = forward, interactive {
            args += ["-o", "ExitOnForwardFailure=yes", "-L", "127.0.0.1:\(port):127.0.0.1:\(port)"]
        } else {
            args += ["-o", "ClearAllForwardings=yes"]
        }
        if interactive {
            // Set the terminal title and print the actual host after SSH connects.
            let title = "AgentShelf · SSH · " + host.name + " · " + host.detail
            body = "if [ -t 1 ]; then\n" + #"printf '\033]0;%s\007' "# + quote(title) + "\n"
                + #"printf '[AgentShelf] SSH  %s  |  %s  |  %s\n' "# + quote(host.detail)
                + #" "$(hostname)" "$(id -un)""# + "\nfi\n" + body
            args += ["-t", "-o", "StrictHostKeyChecking=ask"]
        } else {
            // A dedicated remote terminal sends SIGHUP to the foreground job
            // when this SSH connection is cancelled. Do not allow user input.
            if updating { body = "exec </dev/null\n" + body }
            args += [updating ? "-tt" : "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes"]
        }
        if let p = host.port { args += ["-p", String(p)] }
        args += ["--", host.address, "sh -c " + quote(body)]
        return Invocation(executable: "/usr/bin/ssh", arguments: args)
    }
    static func launch(_ agent: Agent, model: ModelEntry?, forward: Int? = nil) throws -> String {
        try agent.validate()
        try model?.validate()
        var argv = agent.arguments
        let dir = agent.directory.isEmpty ? "" : "cd \(path(agent.directory)) || exit 1\n"
        if agent.kind == .hermes { argv.insert("chat", at: 0) }
        if agent.kind == .dsh {
            let command = path(agent.binary) + " web"
            if let port = forward { argv += ["--host", "127.0.0.1", "--port", String(port), "--no-open"] }
            let extra = argv.map { " " + quote($0) }.joined()
            guard let model else { return dir + "exec " + command + extra }
            let config = ["provider": model.provider.isEmpty ? "deepseek-official" : model.provider, "model": model.model]
            let data = try JSONSerialization.data(withJSONObject: [["id": "agent-default-model", "config": config]], options: [.sortedKeys])
            let json = String(decoding: data, as: UTF8.self)
            return dir + #"""
            p=$(mktemp -d) || exit 1
            trap 'rm "$p/model.yml"; rmdir "$p"' EXIT
            printf '%s\n' \#(quote(json)) > "$p/model.yml" || exit 1
            \#(command) --patch "$p/model.yml"\#(extra)
            """#
        }
        if let model {
            if !model.provider.isEmpty && [.pi, .hermes].contains(agent.kind) {
                argv += ["--provider", model.provider]
            }
            guard !agent.modelFlag.isEmpty else { throw InputError("请先配置模型参数。") }
            argv += [agent.modelFlag, model.model]
        }
        return dir + "exec " + ([path(agent.binary)] + argv.map(quote)).joined(separator: " ")
    }
    static func downloadedInstaller(_ url: String) -> String {
        #"""
        (
          umask 077
          installer_directory=$(mktemp -d "${TMPDIR:-/tmp}/AgentShelf-install.XXXXXXXX") || exit 1
          trap 'rm -f "$installer_directory/install.sh"; rmdir "$installer_directory" 2>/dev/null' EXIT
          trap 'exit 129' HUP
          trap 'exit 130' INT
          trap 'exit 143' TERM
          curl --fail --silent --show-error --location --output "$installer_directory/install.sh" \#(quote(url)) || exit "$?"
          bash "$installer_directory/install.sh"
        )
        """#
    }
    static func probe(_ agent: Agent) throws -> String {
        try agent.validate()
        var adapterProbe = ""
        if case .adapter(let name) = agent.acp {
            let localLauncher = agent.kind == .claude
                ? #"if [ "$adapter" = "$HOME/.local/bin/claude-agent-acp" ] && [ -x "$HOME/.local/bin/claude-acp" ]; then adapter="$HOME/.local/bin/claude-acp"; fi"#
                : ""
            adapterProbe = #"""
            adapter=$(command -v \#(quote(name)) 2>/dev/null || :)
            if [ -f "$adapter" ] && [ -x "$adapter" ]; then
              \#(localLauncher)
              printf 'AS1_ADAPTER\n%s\n' "$adapter"
            fi
            """#
        }
        return #"""
        p=$(command -v \#(path(agent.binary)) 2>/dev/null) || { echo 'AS1_MISSING'; exit 0; }
        if [ ! -f "$p" ] || [ ! -x "$p" ]; then echo 'AS1_MISSING'; exit 0; fi
        link=$(readlink "$p" 2>/dev/null || :)
        \#(adapterProbe)
        printf 'AS1_FOUND\n%s\n%s\n' "$p" "$link"
        NO_COLOR=1 "$p" --version 2>&1
        """#
    }
}

struct Detection: Equatable, Codable {
    enum Source: String, Codable {
        case npm = "npm", brew = "Homebrew", app = "应用内置", native = "独立安装", other = "本地命令"
    }
    let path: String
    let version: String
    let source: Source
    let link: String
    var adapterPath: String? = nil
    var fromChatGPT: Bool { (path + link).contains("ChatGPT.app/Contents/") }
    static func parse(_ result: RunResult, for agent: Agent) -> AgentState {
        let output = result.output.trimmed
        guard result.status == 0 else {
            if result.timedOut { return .error("连接或版本检测超时，请检查网络和命令路径。") }
            return .error(output.isEmpty ? "检测失败，退出码 \(result.status)" : String(output.suffix(640)))
        }
        let lines = result.output.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "AS1_FOUND"), lines.count > start + 2 else {
            if lines.contains("AS1_MISSING") { return .missing }
            return .error("未收到版本信息，请检查登录环境。")
        }
        let p = lines[start + 1], link = lines[start + 2]
        let target = p + "|" + link
        let src: Source
        if target.contains(".app/Contents/") { src = .app }
        else if let package = agent.kind.package, target.contains("/node_modules/\(package)/") { src = .npm }
        else if target.contains("/Caskroom/") || link.contains("Cellar/") { src = .brew }
        else if [.antigravity, .hermes].contains(agent.kind) { src = .native }
        else { src = .other }
        let versionLines = lines.dropFirst(start + 3).joined(separator: " ")
        let pattern = #"(?<![0-9.])\d+\.\d+(?:\.\d+)?(?:[-+][a-zA-Z0-9.+-]+)?"#
        var version = "版本未知"
        if let r = versionLines.range(of: pattern, options: .regularExpression) { version = String(versionLines[r].prefix(48)) }
        let adapter = start >= 2 && lines[start-2] == "AS1_ADAPTER" && lines[start-1].hasPrefix("/")
            ? lines[start-1] : nil
        return .installed(Detection(path: p, version: version, source: src, link: link, adapterPath: adapter))
    }
}

enum AgentState: Equatable {
    case unknown, scanning, missing, installed(Detection), error(String)
    var found: Detection? {
        if case .installed(let detection) = self { return detection }
        return nil
    }
    var errorText: String? {
        if case .error(let text) = self { return text }
        return nil
    }
}

enum Maintenance: String {
    case install = "安装", update = "更新", uninstall = "卸载"
}
struct Operation {
    var action: Maintenance
    var host: Computer
    var agent: Agent
    var script: String
    var note: String
    var opensChatGPT = false
    static func plan(_ action: Maintenance, _ agent: Agent, _ host: Computer, _ found: Detection?) -> Operation {
        var cmd = ""
        var note = ""
        var opensApp = false
        if action == .install {
            if !agent.installCommand.isEmpty { cmd = agent.installCommand }
            else if agent.kind == .hermes { cmd = Shell.downloadedInstaller("https://hermesagent.com/install.sh") }
            else if agent.kind == .antigravity { cmd = Shell.downloadedInstaller("https://antigravity.google/cli/install.sh") }
            else if agent.kind == .pi { cmd = "npm install -g --ignore-scripts @earendil-works/pi-coding-agent@latest" }
            else if let pkg = agent.kind.package { cmd = "npm install -g \(pkg)@latest" }
        } else if action == .uninstall, let custom = agent.uninstallCommand?.trimmed, !custom.isEmpty {
            cmd = custom
        } else if action == .update && !agent.updateCommand.isEmpty {
            cmd = agent.updateCommand
        } else if let d = found {
            if d.source == .app {
                opensApp = action == .update && d.fromChatGPT && host.local
                note = "这个命令随\(d.fromChatGPT ? " ChatGPT " : "桌面")应用分发。请在原应用中检查更新，避免覆盖其安装路径。"
            } else if d.source == .npm, let pkg = agent.kind.package {
                let base = URL(fileURLWithPath: d.path).deletingLastPathComponent().deletingLastPathComponent().path
                if agent.kind == .pi && action == .update {
                    cmd = Shell.path(agent.binary) + " update --self"
                } else {
                    let sub = action == .uninstall ? "uninstall" : "install"
                    let suffix = action == .uninstall ? "" : "@latest"
                    cmd = "npm \(sub) -g --prefix \(Shell.quote(base)) \(pkg)\(suffix)"
                }
            } else if d.source == .brew, agent.kind == .codex, (d.link + d.path).contains("Caskroom/codex/") {
                cmd = "brew \(action == .uninstall ? "uninstall" : "upgrade") --cask codex"
            } else if action == .update && d.source == .native && [.hermes, .antigravity].contains(agent.kind) {
                cmd = Shell.path(agent.binary) + " update"
            }
        }
        if action == .uninstall {
            note = "这会从该设备卸载程序，所有共用它的配置都会受影响。列表中的配置会保留。"
        }
        if cmd.isEmpty && note.isEmpty { note = "没有可靠的默认命令。请根据实际安装渠道填写命令，或先在终端中完成操作。" }
        if action == .update && cmd.contains("@latest") && found?.version.contains("-") == true {
            note = "当前是预发布版本。npm 的 latest 标签可能指向更早的稳定版，请确认目标版本。"
        }
        return Operation(action: action, host: host, agent: agent, script: cmd, note: note, opensChatGPT: opensApp)
    }
}
