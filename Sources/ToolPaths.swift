import Foundation

enum ToolPaths {
    /// launchd hands the agent a bare PATH, so the usual Homebrew prefixes come first; whatever PATH the
    /// LaunchAgent sets, such as a Nix profile's bin, is searched after them.
    static let search: [String] = {
        let defaults = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        let inherited = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        return (defaults + inherited).filter { !$0.isEmpty && seen.insert($0).inserted }
    }()
}
