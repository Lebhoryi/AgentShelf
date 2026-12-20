import Foundation

struct AppVersion: Equatable {
    let version: String
    let build: String
    let channel: String
    let localBuild: Bool

    static var current: AppVersion {
        let info = Bundle.main.infoDictionary
        // Test runners and command-line launchers carry their own bundle version.
        return AppVersion(infoDictionary: info?["AgentShelfReleaseChannel"] == nil ? nil : info)
    }

    init(infoDictionary: [String: Any]?) {
        let version = Self.value("CFBundleShortVersionString", in: infoDictionary)
        let build = Self.value("CFBundleVersion", in: infoDictionary)
        self.version = version ?? "0.1.0"
        self.build = build ?? "local"
        let localBuild = version == nil || build == nil
        self.localBuild = localBuild
        let configuredChannel = Self.value("AgentShelfReleaseChannel", in: infoDictionary)?.lowercased() ?? "dev"
        channel = localBuild ? "dev" : configuredChannel
    }

    var development: Bool { channel == "dev" || localBuild }
    var displayVersion: String {
        let suffix = ["stable", "release"].contains(channel) ? "" : "-" + channel
        return "v" + version + suffix
    }
    var buildDescription: String { localBuild ? "开发构建" : "build " + build }
    var detail: String { displayVersion + " · " + buildDescription }
    var aboutVersion: String { displayVersion + (development ? "（开发版）" : "") }

    private static func value(_ key: String, in dictionary: [String: Any]?) -> String? {
        guard let raw = dictionary?[key] as? String else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
