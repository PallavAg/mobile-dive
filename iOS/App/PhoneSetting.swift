import Foundation

/// Settings that are one switch, and where iOS keeps them.
struct PhoneSetting: Equatable {
    let name: String, address: String
    /// Rows to open on the way, then the row with the switch.
    var way = [String]()
    let row: String
    /// The row to tap for off. Such a row has no switch.
    var other: String?

    private static let home = "prefs:root="
    static let dark = Self(name: "Dark Mode", address: "settings-navigation://com.apple.Settings.Appearance", row: "Dark", other: "Light")
    private static let all: [([String], Self)] = [
        (["dark mode", "dark", "dark appearance", "night mode"], dark),
        (["bluetooth"], .init(name: "Bluetooth", address: home + "Bluetooth", row: "Bluetooth")),
        (["airplane mode", "flight mode", "aeroplane mode"], .init(name: "Airplane Mode", address: home + "ROOT", row: "Airplane Mode")),
        (["low power mode", "low power", "battery saver", "power saving mode"], .init(name: "Low Power Mode", address: home + "BATTERY_USAGE", way: ["Power Mode"], row: "Low Power Mode")),
        (["silent mode", "silent"], .init(name: "Silent Mode", address: home + "Sounds", row: "Silent Mode")),
        (["true tone"], .init(name: "True Tone", address: home + "DISPLAY", row: "True Tone")),
        (["raise to wake"], .init(name: "Raise to Wake", address: home + "DISPLAY", row: "Raise to Wake")),
        (["bold text"], .init(name: "Bold Text", address: dark.address, row: "Bold Text")),
        (["cellular data", "mobile data", "cellular"], .init(name: "Cellular Data", address: home + "MOBILE_DATA_SETTINGS_ID", row: "Cellular Data")),
        (["personal hotspot", "hotspot"], .init(name: "Personal Hotspot", address: home + "INTERNET_TETHERING", row: "Allow Others to Join")),
        (["location services", "location"], .init(name: "Location Services", address: home + "Privacy&path=LOCATION", row: "Location Services")),
    ]
    private static let pages: [([String], String, String)] = [
        (["bluetooth"], "Bluetooth", "Bluetooth"), (["wi-fi", "wifi", "wi fi"], "Wi-Fi", "WIFI"), (["battery"], "Battery", "BATTERY_USAGE"),
        (["display", "display and brightness", "brightness"], "Display & Brightness", "DISPLAY"), (["sound", "sounds", "sounds and haptics"], "Sounds & Haptics", "Sounds"),
        (["notification", "notifications"], "Notifications", "NOTIFICATIONS_ID"), (["cellular", "mobile data"], "Cellular", "MOBILE_DATA_SETTINGS_ID"),
        (["hotspot", "personal hotspot"], "Personal Hotspot", "INTERNET_TETHERING"), (["general"], "General", "General"), (["focus"], "Focus", "DO_NOT_DISTURB"),
        (["storage", "iphone storage"], "iPhone Storage", "General&path=STORAGE_MGMT"), (["software update", "update"], "Software Update", "General&path=SOFTWARE_UPDATE_LINK"),
        (["about"], "About", "General&path=About"), (["accessibility"], "Accessibility", "ACCESSIBILITY"), (["location", "location services"], "Location Services", "Privacy&path=LOCATION"),
        (["wallpaper"], "Wallpaper", "Wallpaper"), (["control center"], "Control Center", "ControlCenter"), (["siri"], "Siri", "SIRI"),
    ]
    /// Every address this app may hand to Settings.
    static let addresses: Set<String> = Set(all.map(\.1.address) + pages.map { home + $0.2 })

    static func asked(_ plain: String) -> (Self, Bool)? {
        // "Switch to light mode" is dark mode off.
        if OwnerWords.match("^((?:switch|change|set|go|turn|put)(?: it| my phone| the phone| my iphone| my screen| the screen| everything)?(?: to| into| on)? (?:light mode|light|light appearance))$", plain) != nil || ["light mode", "turn light mode on", "enable light mode"].contains(plain) { return (dark, false) }
        if OwnerWords.match("^((?:switch|change|set|go|put)(?: it| my phone| the phone| my iphone| my screen| the screen| everything)?(?: to| into) (?:dark mode|dark))$", plain) != nil { return (dark, true) }
        let shapes: [(String, Bool)] = [("^(?:turn|switch|put) on(?: the| my)? (.+)$", true), ("^(?:turn|switch|put)(?: the| my)? (.+) on$", true), ("^(?:enable|activate)(?: the| my)? (.+)$", true), ("^(.+) on$", true),
                                        ("^(?:turn|switch) off(?: the| my)? (.+)$", false), ("^(?:turn|switch)(?: the| my)? (.+) off$", false), ("^(?:disable|deactivate)(?: the| my)? (.+)$", false), ("^(.+) off$", false)]
        for (shape, on) in shapes {
            if let name = OwnerWords.match(shape, plain), let found = all.first(where: { $0.0.contains(name) }) { return (found.1, on) }
        }
        return nil
    }
    static func page(_ plain: String) -> (String, String)? {
        let shapes = ["^(?:open|show|show me|go to|take me to|see)(?: the| my)? (.+?) (?:settings|setting|page)$", "^(?:open|show|show me|go to)(?: the)? settings (?:for|of)(?: the| my)? (.+)$", "^(?:open|show|show me|go to)(?: the| my)? (.+) in(?: the)? settings$",
                      "^(?:check for|check|open|show me)(?: a| my| the)? (software update|iphone storage|storage)s?$"]
        for shape in shapes {
            if let name = OwnerWords.match(shape, plain)?.replacingOccurrences(of: " & ", with: " and "), let found = pages.first(where: { $0.0.contains(name) }) { return (found.1, home + found.2) }
        }
        return nil
    }
}
