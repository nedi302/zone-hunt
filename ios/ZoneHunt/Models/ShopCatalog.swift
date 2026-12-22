import Foundation

/// Items that can be bought with survival coins during a round.
/// Mirrors ShopCatalog.java so prices, roles and effects match Android.
enum ShopCatalog {
    static let secondsPerCoin = 5
    static let priceBaseMinutes = 30

    static let itemFakeMarker = "FAKE_MARKER"
    static let itemGhost = "GHOST"
    static let itemRadar = "RADAR"
    static let itemZombieDecoy = "ZOMBIE_DECOY"
    static let itemZombieCamo = "ZOMBIE_CAMO"
    static let itemZombieSense = "ZOMBIE_SENSE"
    static let itemAssassinTrack = "ASSASSIN_TRACK"
    static let itemAssassinShadow = "ASSASSIN_SHADOW"
    static let itemAssassinRadar = "ASSASSIN_RADAR"
    static let itemIceDecoy = "ICE_DECOY"
    static let itemIceTea = "ICE_TEA"
    static let itemIceThermal = "ICE_THERMAL"

    struct Item: Hashable, Identifiable {
        let id: String
        let nameKey: String
        let descriptionKey: String
        /// Empty for everyone, otherwise the required player role.
        let role: String
        let basePrice: Int
    }

    static let fakeMarker = Item(id: itemFakeMarker, nameKey: "shop_item_decoy_name",
                                 descriptionKey: "shop_item_decoy_description", role: "HIDER", basePrice: 90)
    static let ghost = Item(id: itemGhost, nameKey: "shop_item_ghost_name",
                            descriptionKey: "shop_item_ghost_description", role: "HIDER", basePrice: 180)
    static let radar = Item(id: itemRadar, nameKey: "shop_item_radar_name",
                            descriptionKey: "shop_item_radar_description", role: "SEEKER", basePrice: 150)

    static let zombieDecoy = Item(id: itemZombieDecoy, nameKey: "shop_item_zombie_decoy_name",
                                  descriptionKey: "shop_item_zombie_decoy_description", role: "HIDER", basePrice: 90)
    static let zombieCamo = Item(id: itemZombieCamo, nameKey: "shop_item_zombie_camo_name",
                                 descriptionKey: "shop_item_zombie_camo_description", role: "HIDER", basePrice: 180)
    static let zombieSense = Item(id: itemZombieSense, nameKey: "shop_item_zombie_sense_name",
                                  descriptionKey: "shop_item_zombie_sense_description", role: "ZOMBIE", basePrice: 150)

    static let assassinTrack = Item(id: itemAssassinTrack, nameKey: "shop_item_assassin_track_name",
                                   descriptionKey: "shop_item_assassin_track_description", role: "ASSASSIN", basePrice: 90)
    static let assassinShadow = Item(id: itemAssassinShadow, nameKey: "shop_item_assassin_shadow_name",
                                    descriptionKey: "shop_item_assassin_shadow_description", role: "ASSASSIN", basePrice: 180)
    static let assassinRadar = Item(id: itemAssassinRadar, nameKey: "shop_item_assassin_radar_name",
                                    descriptionKey: "shop_item_assassin_radar_description", role: "ASSASSIN", basePrice: 150)

    static let iceDecoy = Item(id: itemIceDecoy, nameKey: "shop_item_ice_decoy_name",
                               descriptionKey: "shop_item_ice_decoy_description", role: "HIDER", basePrice: 90)
    static let iceTea = Item(id: itemIceTea, nameKey: "shop_item_ice_tea_name",
                             descriptionKey: "shop_item_ice_tea_description", role: "HIDER", basePrice: 150)
    static let iceThermal = Item(id: itemIceThermal, nameKey: "shop_item_ice_thermal_name",
                                 descriptionKey: "shop_item_ice_thermal_description", role: "SEEKER", basePrice: 150)

    static let classicItems = [fakeMarker, ghost, radar]
    static let zombieItems = [zombieDecoy, zombieCamo, zombieSense]
    static let assassinItems = [assassinTrack, assassinShadow, assassinRadar]
    static let iceItems = [iceDecoy, iceTea, iceThermal]

    static let items: [Item] = [
        fakeMarker, ghost, radar,
        zombieDecoy, zombieCamo, zombieSense,
        assassinTrack, assassinShadow, assassinRadar,
        iceDecoy, iceTea, iceThermal
    ]

    static func itemsFor(_ settings: GameSettings?) -> [Item] {
        let mode = settings?.mode ?? GameSettings.modeClassic
        if mode == GameSettings.modeZombie { return zombieItems }
        if mode == GameSettings.modeAssassin { return assassinItems }
        if mode == GameSettings.modeIce { return iceItems }
        return classicItems
    }

    static func find(_ id: String) -> Item? {
        return items.first { $0.id == id }
    }

    static func isDecoy(_ item: Item?) -> Bool {
        guard let id = item?.id else { return false }
        return id == itemFakeMarker || id == itemZombieDecoy || id == itemAssassinTrack || id == itemIceDecoy
    }

    static func isGhost(_ item: Item?) -> Bool {
        guard let id = item?.id else { return false }
        return id == itemGhost || id == itemZombieCamo || id == itemAssassinShadow
    }

    static func isRadar(_ item: Item?) -> Bool {
        guard let id = item?.id else { return false }
        return id == itemRadar || id == itemZombieSense || id == itemAssassinRadar || id == itemIceThermal
    }

    static func isThaw(_ item: Item?) -> Bool {
        return item?.id == itemIceTea
    }

    static func canUse(_ item: Item?, _ player: Player?) -> Bool {
        guard let item = item, let player = player, player.alive else { return false }
        if isThaw(item) {
            return player.isHider && !player.infected
        }
        if player.frozen { return false }
        switch item.role {
        case "HIDER": return player.isHider && !player.infected
        case "SEEKER": return player.isSeeker
        case "ZOMBIE": return player.isZombie
        case "ASSASSIN": return player.isAssassin
        default: return true
        }
    }

    static func roleLabelKey(_ item: Item?) -> String {
        switch item?.role {
        case "HIDER": return "shop_role_hider_only"
        case "SEEKER": return "shop_role_seeker_only"
        case "ZOMBIE": return "shop_role_zombie_only"
        case "ASSASSIN": return "shop_role_assassin_only"
        default: return ""
        }
    }

    static func priceFor(_ settings: GameSettings?, _ item: Item?) -> Int {
        guard let item = item else { return 0 }
        let minutes = settings == nil ? 30 : GameSettings.clamp(settings!.roundMinutes, 5, 120)
        let scaled = Double(item.basePrice) * (Double(minutes) / Double(priceBaseMinutes))
        let rounded = Int((scaled / 5.0).rounded()) * 5
        return max(5, rounded)
    }

    static func priceFor(_ settings: GameSettings?, _ itemId: String) -> Int {
        return priceFor(settings, find(itemId))
    }

    static func coinsForRound(_ settings: GameSettings?) -> Int {
        let minutes = settings == nil ? 30 : GameSettings.clamp(settings!.roundMinutes, 5, 120)
        return max(1, minutes * 60 / secondsPerCoin)
    }
}
