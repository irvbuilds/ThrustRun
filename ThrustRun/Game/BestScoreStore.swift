import Foundation

/// Keeps the best distance between launches.
struct BestScoreStore {
    private let defaults: UserDefaults
    private let key = "bestScore"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var best: Int { defaults.integer(forKey: key) }

    func record(_ score: Int) {
        if score > best { defaults.set(score, forKey: key) }
    }

    func reset() {
        defaults.removeObject(forKey: key)
    }
}
