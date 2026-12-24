import Foundation

struct SplitPolicy {
    struct Key: Hashable {
        let app: String
        let pid: Int32
        let window: UInt32
    }
    var primary: [String: Key] = [:]
    var slots: [Int: Key] = [:]
    static func eligible(_ id: String) -> Bool {
        id != "com.apple.finder" && id != "com.winman.app" && !id.hasPrefix("com.winman.tile.")
    }
    static let chrome = "com.google.Chrome"

    mutating func update(_ windows: [Key], reserveBlue: Bool = false) {
        let keys = windows.filter { Self.eligible($0.app) }
        let live = Set(keys)
        primary = primary.filter { live.contains($0.value) }
        for key in keys where primary[key.app] == nil { primary[key.app] = key }
        let extra = keys.filter { primary[$0.app] != $0 }
        slots = slots.filter { extra.contains($0.value) }
        // A pinned blue tile is Chrome's second window even if the original
        // primary closes or a different app already occupies another slot.
        if reserveBlue {
            if slots[0]?.app != Self.chrome { slots[0] = nil }
            if slots[0] == nil, let second = extra.first(where: { $0.app == Self.chrome }) {
                slots = slots.filter { $0.value != second }
                slots[0] = second
            }
        }
        for key in extra where !slots.values.contains(key) {
            guard let free = ((reserveBlue ? 1 : 0)..<6).first(where: { slots[$0] == nil }) else { break }
            slots[free] = key
        }
    }
}
