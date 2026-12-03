import Foundation

/// Keeps a week of CPU / memory / disk samples per host on disk, so graphs survive restarts.
/// Older than an hour, samples are thinned to one per 5 minutes.
final class HistoryStore {
    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AmSaber")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private let url = HistoryStore.dir.appendingPathComponent("history.json")
    private var lastSave = Date.distantPast

    func load() -> [String: [HostStatus.Sample]] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode([String: [HostStatus.Sample]].self, from: data)) ?? [:]
    }

    func save(_ all: [String: [HostStatus.Sample]], force: Bool = false) {
        guard force || Date().timeIntervalSince(lastSave) > 300 else { return }
        lastSave = Date()
        let thinned = all.mapValues(HistoryStore.thin)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        if let data = try? enc.encode(thinned) { try? data.write(to: url, options: .atomic) }
    }

    static func thin(_ samples: [HostStatus.Sample]) -> [HostStatus.Sample] {
        let hourAgo = Date().addingTimeInterval(-3600)
        var out: [HostStatus.Sample] = []
        var lastBucket = -1
        for s in samples {
            if s.at >= hourAgo { out.append(s); continue }
            let bucket = Int(s.at.timeIntervalSince1970 / 300)
            if bucket != lastBucket { out.append(s); lastBucket = bucket }
        }
        return out
    }
}
