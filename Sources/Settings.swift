import Foundation
import Combine
import ServiceManagement

enum Interval: String, CaseIterable, Identifiable {
    case hour, day, week, manual
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hour: return "Раз в час"
        case .day: return "Раз в день"
        case .week: return "Раз в неделю"
        case .manual: return "Вручную"
        }
    }
    var seconds: TimeInterval? {
        switch self {
        case .hour: return 3600
        case .day: return 86400
        case .week: return 7 * 86400
        case .manual: return nil
        }
    }
}

enum MinSize: Int, CaseIterable, Identifiable {
    case screen = 0, fullHD = 1920, twoK = 2560, fourK = 3840
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .screen: return "Под мой экран"
        case .fullHD: return "Full HD (1920)"
        case .twoK: return "2K (2560)"
        case .fourK: return "4K (3840)"
        }
    }
}

struct Topic { let title: String; let query: String }

let presetTopics: [Topic] = [
    Topic(title: "Природа", query: "nature landscape"),
    Topic(title: "Горы", query: "mountains"),
    Topic(title: "Море и пляжи", query: "ocean beach"),
    Topic(title: "Лес", query: "forest"),
    Topic(title: "Озёра и реки", query: "lake"),
    Topic(title: "Водопады", query: "waterfall"),
    Topic(title: "Город", query: "city skyline"),
    Topic(title: "Ночной город", query: "city night"),
    Topic(title: "Космос", query: "galaxy stars"),
    Topic(title: "Сев. сияние", query: "aurora borealis"),
    Topic(title: "Архитектура", query: "architecture"),
    Topic(title: "Животные", query: "wildlife"),
    Topic(title: "Цветы", query: "flowers"),
    Topic(title: "Пустыня", query: "desert"),
    Topic(title: "Зима", query: "winter snow landscape"),
    Topic(title: "Осень", query: "autumn landscape"),
    Topic(title: "Минимализм", query: "minimal landscape"),
    Topic(title: "Закаты", query: "sunset"),
]

@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    @Published var topics: Set<String> { didSet { d.set(Array(topics), forKey: "topics") } }
    @Published var customTopics: String { didSet { d.set(customTopics, forKey: "customTopics") } }
    @Published var interval: Interval { didSet { d.set(interval.rawValue, forKey: "interval") } }
    @Published var minSize: MinSize { didSet { d.set(minSize.rawValue, forKey: "minSize") } }
    @Published var keepCount: Int { didSet { d.set(keepCount, forKey: "keepCount") } }
    @Published var sameOnAllScreens: Bool { didSet { d.set(sameOnAllScreens, forKey: "sameOnAllScreens") } }
    /// Время смены для «раз в день» / «раз в неделю» — минуты от полуночи (600 = 10:00).
    @Published var changeMinutes: Int { didSet { d.set(changeMinutes, forKey: "changeMinutes") } }
    /// День недели для «раз в неделю»: 1 = воскресенье … 2 = понедельник (как в Calendar).
    @Published var changeWeekday: Int { didSet { d.set(changeWeekday, forKey: "changeWeekday") } }

    @Published var pixabayOn: Bool { didSet { d.set(pixabayOn, forKey: "pixabayOn") } }
    @Published var wikimediaOn: Bool { didSet { d.set(wikimediaOn, forKey: "wikimediaOn") } }
    @Published var wallhavenOn: Bool { didSet { d.set(wallhavenOn, forKey: "wallhavenOn") } }
    @Published var nasaOn: Bool { didSet { d.set(nasaOn, forKey: "nasaOn") } }

    // Для себя ключи лежат в настройках; для раздачи — лучше Keychain или свой сервер.
    @Published var pixabayKey: String { didSet { d.set(pixabayKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "pixabayKey") } }

    /// Автозапуск через системный механизм (SMAppService) — работает и в песочнице App Store.
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do { if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { launchAtLogin = SMAppService.mainApp.status == .enabled }
        }
    }

    private init() {
        var t = Set(d.stringArray(forKey: "topics") ?? ["Природа", "Горы", "Море и пляжи", "Космос"])
        if t.remove("Северное сияние") != nil { t.insert("Сев. сияние") }   // переименовано 29.11.2026
        topics = t
        customTopics = d.string(forKey: "customTopics") ?? ""
        interval = Interval(rawValue: d.string(forKey: "interval") ?? "") ?? .day
        minSize = MinSize(rawValue: d.object(forKey: "minSize") as? Int ?? 0) ?? .screen
        keepCount = d.object(forKey: "keepCount") as? Int ?? 30
        sameOnAllScreens = d.object(forKey: "sameOnAllScreens") as? Bool ?? true
        changeMinutes = d.object(forKey: "changeMinutes") as? Int ?? 600
        changeWeekday = d.object(forKey: "changeWeekday") as? Int ?? 2
        pixabayOn = d.object(forKey: "pixabayOn") as? Bool ?? true
        wikimediaOn = d.object(forKey: "wikimediaOn") as? Bool ?? true
        wallhavenOn = d.object(forKey: "wallhavenOn") as? Bool ?? true
        nasaOn = d.object(forKey: "nasaOn") as? Bool ?? true
        pixabayKey = d.string(forKey: "pixabayKey") ?? ""
    }

    /// Поисковые запросы (по-английски — так стоки находят лучше всего).
    var queries: [String] {
        var q = presetTopics.filter { topics.contains($0.title) }.map(\.query)
        q += customTopics.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return q.isEmpty ? ["nature landscape"] : q
    }

    func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Источники, которые сейчас участвуют в ротации.
    var activeProviders: [PhotoProvider] {
        var p: [PhotoProvider] = []
        // Unsplash и Pexels убраны 29.11.2026.
        if pixabayOn, !trimmed(pixabayKey).isEmpty { p.append(Pixabay(key: trimmed(pixabayKey))) }
        if nasaOn { p.append(NASA()) }
        if wikimediaOn { p.append(WikimediaFeatured()) }
        if wallhavenOn { p.append(Wallhaven()) }
        if p.isEmpty { p.append(WikimediaFeatured()) }   // совсем без источников не остаёмся
        return p
    }
}
