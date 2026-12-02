import Foundation

/// Which parts of the app exist at all. Read once at launch: a change in config.json takes a restart.
/// Reviews always run, since the menu bar badge counts them.
struct Features: Equatable {
    var epic = true
    var argo = true
    var roulette = true
    /// Off for builds whose installation someone else owns, such as a Nix package, which an in-place update would fight.
    var updates = true
}

extension Features: Codable {
    private enum CodingKeys: String, CodingKey {
        case epic, argo, roulette, updates
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Features()
        epic = try container.decodeIfPresent(Bool.self, forKey: .epic) ?? defaults.epic
        argo = try container.decodeIfPresent(Bool.self, forKey: .argo) ?? defaults.argo
        roulette = try container.decodeIfPresent(Bool.self, forKey: .roulette) ?? defaults.roulette
        updates = try container.decodeIfPresent(Bool.self, forKey: .updates) ?? defaults.updates
    }
}
