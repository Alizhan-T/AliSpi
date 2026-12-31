import Foundation

/// Asks GitHub once a day whether a newer AliSpi is out. Nothing about the user or the searches is sent.
@MainActor
final class Updates: ObservableObject {
    struct Release: Equatable {
        let version: String
        let page: URL
    }

    @Published private(set) var newer: Release?
    private static let checkedKey = "updatesChecked", versionKey = "updatesVersion"

    func check() async {
        let store = UserDefaults.standard
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard !current.isEmpty, let home = URL(string: "https://github.com/Alizhan-T/AliSpi/releases/latest") else { return }
        if let known = store.string(forKey: Self.versionKey), Self.isNewer(known, than: current) { newer = Release(version: known, page: home) }
        guard Date().timeIntervalSince1970 - store.double(forKey: Self.checkedKey) > 20 * 3600,
              let api = URL(string: "https://api.github.com/repos/Alizhan-T/AliSpi/releases/latest") else { return }
        var ask = URLRequest(url: api, timeoutInterval: 10)
        ask.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, answer) = try? await URLSession.shared.data(for: ask), (answer as? HTTPURLResponse)?.statusCode == 200,
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = body["tag_name"] as? String else { return }
        store.set(Date().timeIntervalSince1970, forKey: Self.checkedKey)
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        store.set(latest, forKey: Self.versionKey)
        newer = Self.isNewer(latest, than: current) ? Release(version: latest, page: home) : nil
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let parts = [a, b].map { $0.split(separator: ".").map { Int($0) ?? 0 } }
        for i in 0..<max(parts[0].count, parts[1].count) {
            let x = i < parts[0].count ? parts[0][i] : 0, y = i < parts[1].count ? parts[1][i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
