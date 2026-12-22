import Foundation

/// Mode-aware labels for the replay list and player.
enum ReplayTexts {
    private static func modeLabelKey(_ mode: String) -> String {
        let normalized = GameSettings.normalizeMode(mode)
        if normalized == GameSettings.modeZombie { return "mode_zombie" }
        if normalized == GameSettings.modeAssassin { return "mode_assassin" }
        if normalized == GameSettings.modeIce { return "mode_ice" }
        return "mode_classic"
    }

    static func modeLabel(_ mode: String) -> String {
        return L10n.t(modeLabelKey(mode))
    }

    static func roleLabelKey(_ mode: String, _ role: String) -> String {
        let normalized = GameSettings.normalizeMode(mode)
        let seeker = role == "SEEKER"
        if normalized == GameSettings.modeAssassin { return "game_role_assassin_lower" }
        if normalized == GameSettings.modeZombie {
            return seeker ? "game_role_zombie_lower" : "game_role_survivor_lower"
        }
        if normalized == GameSettings.modeIce {
            return seeker ? "game_role_ice_hunter_lower" : "game_role_hider_lower"
        }
        return seeker ? "game_role_seeker_lower" : "game_role_hider_lower"
    }

    static func roleLabel(_ mode: String, _ role: String) -> String {
        return L10n.t(roleLabelKey(mode, role))
    }

    static func legendSuffixKey(_ mode: String, _ role: String) -> String? {
        let normalized = GameSettings.normalizeMode(mode)
        if role != "SEEKER" { return nil }
        if normalized == GameSettings.modeZombie { return "replay_legend_zombie_suffix" }
        if normalized == GameSettings.modeIce { return "replay_legend_ice_suffix" }
        if normalized == GameSettings.modeClassic { return "replay_legend_seeker_suffix" }
        return nil
    }

    static func legendSuffix(_ mode: String, _ role: String) -> String {
        guard let key = legendSuffixKey(mode, role) else { return "" }
        return L10n.t(key)
    }

    static func outcome(_ replay: GameReplay?) -> String {
        guard let replay = replay else { return L10n.t("replay_aborted") }
        let winner = replay.winner
        switch winner {
        case "SEEKER": return L10n.t("replay_winner_seeker")
        case "HIDERS": return L10n.t("replay_winner_hiders")
        case "ZOMBIES": return L10n.t("replay_winner_zombies_full")
        case "SURVIVORS": return L10n.t("replay_winner_survivors_full")
        case "ICE": return L10n.t("replay_winner_ice_hunter")
        default:
            if winner.hasPrefix("ASSASSIN:") {
                let id = String(winner.dropFirst("ASSASSIN:".count))
                let name = replay.findTrack(id)?.name ?? "?"
                return L10n.t("replay_result_assassin", name)
            }
            return L10n.t("replay_aborted")
        }
    }
}
