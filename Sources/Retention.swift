// Optional clean-up of old captures. Off unless you choose a period. Files go to the Trash,
// and captures you corrected are kept.

import Foundation

enum Retention: Int, CaseIterable {
    case never = 0, day = 1, week = 7, month = 30, quarter = 90

    static let audioKey = "keepAudioDays"
    static let captureKey = "keepCaptureDays"

    var title: String {
        switch self {
        case .never: return "Forever"
        case .day: return "1 day"
        default: return "\(rawValue) days"
        }
    }

    static func get(_ key: String) -> Retention {
        Retention(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .never
    }

    static func set(_ value: Retention, _ key: String) {
        UserDefaults.standard.set(value.rawValue, forKey: key)
    }

    /// Only touches point_<id> files whose JSON carries that same id, so other things in a
    /// folder you chose yourself are safe.
    static func sweep(dir: URL, audio: Retention, captures: Retention, now: Date = Date(),
                      remove: (URL) -> Void = { try? FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        guard audio != .never || captures != .never else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for json in files where json.pathExtension == "json" {
            guard let data = try? Data(contentsOf: json),
                  let meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let id = (meta["id"] as? NSNumber)?.intValue,
                  json.lastPathComponent == "point_\(id).json",
                  !(meta["reference"] is String) else { continue }
            let age = now.timeIntervalSince1970 - Double(id) / 1000
            func expired(_ r: Retention) -> Bool { r != .never && age > Double(r.rawValue) * 86400 }
            let wav = dir.appendingPathComponent("point_\(id).wav")
            let png = dir.appendingPathComponent("point_\(id).png")
            let gone = expired(captures) ? [wav, png, json] : expired(audio) ? [wav] : []
            for url in gone where FileManager.default.fileExists(atPath: url.path) { remove(url) }
        }
    }

    static func sweepNow() {
        let dir = CAPTURES_DIR, audio = get(audioKey), captures = get(captureKey)
        DispatchQueue.global(qos: .utility).async {
            sweep(dir: dir, audio: audio, captures: captures)
            DispatchQueue.main.async { NotificationCenter.default.post(name: CaptureStore.didChange, object: nil) }
        }
    }
}
