import AppKit
import SwiftUI

/// User preferences, stored in UserDefaults. Nothing secret lives here:
/// SSH keys stay in ~/.ssh and AWS credentials stay with the aws CLI.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d: UserDefaults

    @Published var scanRoots: [String] { didSet { d.set(scanRoots, forKey: "scanRoots") } }
    @Published var awsEnabled: Bool { didSet { d.set(awsEnabled, forKey: "awsEnabled") } }
    @Published var awsProfile: String { didSet { d.set(awsProfile, forKey: "awsProfile") } }
    @Published var awsRegions: [String] { didSet { d.set(awsRegions, forKey: "awsRegions") } }
    @Published var pollSeconds: Double { didSet { d.set(pollSeconds, forKey: "pollSeconds") } }
    /// app service -> host, for Kamal configs whose host comes from an env var we can't see
    @Published var hostOverrides: [String: String] { didSet { d.set(hostOverrides, forKey: "hostOverrides") } }
    @Published var creditsGranted: Double? { didSet { d.set(creditsGranted, forKey: "creditsGranted") } }
    @Published var creditsSince: Date? { didSet { d.set(creditsSince, forKey: "creditsSince") } }
    @Published var notify: Bool { didSet { d.set(notify, forKey: "notify") } }
    @Published var hiddenHosts: [String] { didSet { d.set(hiddenHosts, forKey: "hiddenHosts") } }
    /// Servers added by hand or picked from known_hosts during setup
    @Published var manualServers: [Server] { didSet { d.set(try? JSONEncoder().encode(manualServers), forKey: "manualServers") } }
    /// host -> SSH user chosen in the app; beats ssh config, Kamal and the defaults ("" = let ssh decide)
    @Published var sshUsers: [String: String] { didSet { d.set(sshUsers, forKey: "sshUsers") } }
    /// Setup has been finished (or skipped). Until then nothing is polled.
    @Published var onboarded: Bool { didSet { d.set(onboarded, forKey: "onboarded") } }
    /// Hides restart/stop/clean-up actions (for shared or work machines)
    @Published var readOnly: Bool { didSet { d.set(readOnly, forKey: "readOnly") } }
    /// Run docker through `sudo -n` when the user isn't in the docker group (off: sudo is never used)
    @Published var useSudo: Bool { didSet { d.set(useSudo, forKey: "useSudo") } }
    /// Query Postgres/Redis containers for size and connections (off: databases are never touched)
    @Published var databaseStats: Bool { didSet { d.set(databaseStats, forKey: "databaseStats") } }
    @Published var hotkey: Bool { didSet { d.set(hotkey, forKey: "hotkey"); Hotkey.shared.update() } }
    @Published var appearance: Appearance { didSet { d.set(appearance.rawValue, forKey: "appearance"); appearance.apply() } }

    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var scheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
        func apply() {
            NSApp?.appearance = self == .light ? NSAppearance(named: .aqua) : self == .dark ? NSAppearance(named: .darkAqua) : nil
            Task { @MainActor in Terminals.shared.applyColors() }
        }
    }

    init(defaults: UserDefaults = .standard) {
        d = defaults
        scanRoots = d.stringArray(forKey: "scanRoots") ?? ["~/code"]
        awsEnabled = d.object(forKey: "awsEnabled") as? Bool ?? true
        awsProfile = d.string(forKey: "awsProfile") ?? Prefs.defaultProfile()
        awsRegions = d.stringArray(forKey: "awsRegions") ?? [Prefs.defaultRegion()]
        pollSeconds = d.object(forKey: "pollSeconds") as? Double ?? 30
        hostOverrides = d.dictionary(forKey: "hostOverrides") as? [String: String] ?? [:]
        creditsGranted = d.object(forKey: "creditsGranted") as? Double
        creditsSince = d.object(forKey: "creditsSince") as? Date
        notify = d.object(forKey: "notify") as? Bool ?? true
        hiddenHosts = d.stringArray(forKey: "hiddenHosts") ?? []
        sshUsers = d.dictionary(forKey: "sshUsers") as? [String: String] ?? [:]
        manualServers = (d.data(forKey: "manualServers")).flatMap { try? JSONDecoder().decode([Server].self, from: $0) } ?? []
        // people who used Am Saber before setup existed already have history on disk
        onboarded = d.object(forKey: "onboarded") as? Bool
            ?? FileManager.default.fileExists(atPath: HistoryStore.dir.appendingPathComponent("history.json").path)
        readOnly = d.object(forKey: "readOnly") as? Bool ?? true
        useSudo = d.object(forKey: "useSudo") as? Bool ?? false
        databaseStats = d.object(forKey: "databaseStats") as? Bool ?? false
        hotkey = d.object(forKey: "hotkey") as? Bool ?? true
        appearance = Appearance(rawValue: d.string(forKey: "appearance") ?? "") ?? .system
    }

    /// Prefer a dedicated read-only profile when one exists.
    static func defaultProfile() -> String {
        let cfg = (try? String(contentsOfFile: NSString(string: "~/.aws/config").expandingTildeInPath, encoding: .utf8)) ?? ""
        let creds = (try? String(contentsOfFile: NSString(string: "~/.aws/credentials").expandingTildeInPath, encoding: .utf8)) ?? ""
        if cfg.contains("[profile amsaber]") || creds.contains("[amsaber]") { return "amsaber" }
        return "default"
    }

    static func defaultRegion() -> String {
        let cfg = (try? String(contentsOfFile: NSString(string: "~/.aws/config").expandingTildeInPath, encoding: .utf8)) ?? ""
        for line in cfg.components(separatedBy: .newlines) where line.trimmingCharacters(in: .whitespaces).hasPrefix("region") {
            if let v = line.split(separator: "=").last?.trimmingCharacters(in: .whitespaces), !v.isEmpty { return v }
        }
        return "us-east-1"
    }
}
