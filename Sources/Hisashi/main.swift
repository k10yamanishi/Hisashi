import AppKit

/// 前の名前（NotchIsland）のときに保存した付箋や設定を、初回だけ引き継ぐ
func migrateOldSettings() {
    let d = UserDefaults.standard
    guard !d.bool(forKey: "migratedFromNotchIsland") else { return }
    if let old = d.persistentDomain(forName: "local.notchisland") {
        for (key, value) in old where d.object(forKey: key) == nil {
            d.set(value, forKey: key)
        }
    }
    d.set(true, forKey: "migratedFromNotchIsland")
}

migrateOldSettings()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // Dock に出さない
app.run()
