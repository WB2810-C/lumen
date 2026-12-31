import Foundation
import HandCore

struct Settings: Codable, Equatable {
    var engine = EngineConfig()
    var cameraID: String?
    var hand = Side.unknown
    var showSkeleton = false
    var onboarded = false

    private static let key = "settings"

    static func load() -> Settings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
