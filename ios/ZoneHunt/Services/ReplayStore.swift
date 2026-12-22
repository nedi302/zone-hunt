import Foundation

/// App-private storage for round recordings, mirroring ReplayStore.java.
enum ReplayStore {
    private static let maxReplays = 50
    private static let queue = DispatchQueue(label: "zonenjagd.replay-store")

    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("replays", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private static func sanitize(_ id: String?) -> String {
        guard let id = id else { return "" }
        return String(id.unicodeScalars.compactMap { scalar -> Character? in
            let v = scalar.value
            if (v >= 48 && v <= 57) || (v >= 65 && v <= 90) || (v >= 97 && v <= 122) || v == 45 || v == 95 {
                return Character(String(scalar))
            }
            return nil
        })
    }

    private static func jsonFiles() -> [URL] {
        let dir = directory
        let files = (try? FileManager.default.contentsOfDirectory(at: dir,
                                                                  includingPropertiesForKeys: nil,
                                                                  options: [])) ?? []
        return files.filter { $0.pathExtension == "json" }
    }

    @discardableResult
    static func save(_ replay: GameReplay) -> String {
        let result = queue.sync { () -> String in
            var id = sanitize(replay.id)
            if id.isEmpty {
                id = "replay-\(AppTime.wallMs())"
            }
            replay.id = id
            let dir = directory
            let target = dir.appendingPathComponent(id + ".json")
            let temp = dir.appendingPathComponent(id + ".tmp")
            let text = JSON.encode(replay.toJson())
            do {
                try text.write(to: temp, atomically: true, encoding: .utf8)
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.moveItem(at: temp, to: target)
            } catch {
                try? FileManager.default.removeItem(at: temp)
                return ""
            }
            prune()
            return id
        }
        return result
    }

    static func list() -> [GameReplay] {
        return queue.sync {
            var result: [GameReplay] = []
            for file in jsonFiles() {
                if let replay = read(file) { result.append(replay) }
            }
            result.sort { $0.startedAt > $1.startedAt }
            return result
        }
    }

    static func load(_ id: String) -> GameReplay? {
        return queue.sync {
            let clean = sanitize(id)
            if clean.isEmpty { return nil }
            let file = directory.appendingPathComponent(clean + ".json")
            if !FileManager.default.fileExists(atPath: file.path) { return nil }
            return read(file)
        }
    }

    @discardableResult
    static func delete(_ id: String) -> Bool {
        return queue.sync {
            let clean = sanitize(id)
            if clean.isEmpty { return false }
            let dir = directory
            let target = dir.appendingPathComponent(clean + ".json")
            let existed = FileManager.default.fileExists(atPath: target.path)
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(clean + ".tmp"))
            return existed
        }
    }

    static func count() -> Int {
        return queue.sync { jsonFiles().count }
    }

    private static func read(_ file: URL) -> GameReplay? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let object = JSON.decode(text) else { return nil }
        let replay = GameReplay.fromJson(object)
        if replay.id.isEmpty {
            replay.id = file.deletingPathExtension().lastPathComponent
        }
        return replay
    }

    private static func prune() {
        let files = jsonFiles()
        if files.count <= maxReplays { return }
        let sorted = files.sorted { a, b in
            let ma = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let mb = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return ma < mb
        }
        for i in 0..<(sorted.count - maxReplays) {
            try? FileManager.default.removeItem(at: sorted[i])
        }
    }
}
