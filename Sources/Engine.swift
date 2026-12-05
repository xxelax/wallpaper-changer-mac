import AppKit
import ImageIO
import UniformTypeIdentifiers

struct PhotoInfo: Codable {
    let file: String
    let author: String
    let authorURL: String?
    let pageURL: String?
    let sourceTitle: String
}

@MainActor
final class Engine {
    static let shared = Engine()
    private let d = UserDefaults.standard
    private let fm = FileManager.default

    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Обои")
    var favorites: URL { folder.appendingPathComponent("Избранное") }
    static let ourPrefixes = ["unsplash-", "pexels-", "pixabay-", "openverse-", "nasa-", "wikimedia-", "wallhaven-"]

    private(set) var busy = false
    private(set) var status = ""
    private(set) var current: [String: PhotoInfo] = [:]   // ключ — номер экрана
    private(set) var lastChange: Date?
    private var retryAt: Date?
    private var history: [String] = []
    private var historySet: Set<String> = []
    var onChange: (() -> Void)?

    private init() {
        lastChange = d.object(forKey: "lastChange") as? Date
        history = d.stringArray(forKey: "history") ?? []
        historySet = Set(history)
        if let data = d.data(forKey: "current"), let c = try? JSONDecoder().decode([String: PhotoInfo].self, from: data) { current = c }
    }

    private func save() {
        d.set(lastChange, forKey: "lastChange")
        d.set(history, forKey: "history")
        d.set(try? JSONEncoder().encode(current), forKey: "current")
    }

    /// Когда следующая смена. Считается от последней смены, поэтому если Мак спал в назначенное время —
    /// обои сменятся сразу после пробуждения.
    var nextChange: Date? {
        if let r = retryAt { return r }
        let s = Settings.shared
        guard let l = lastChange else { return s.interval == .manual ? nil : Date() }
        var c = DateComponents(hour: s.changeMinutes / 60, minute: s.changeMinutes % 60)
        switch s.interval {
        case .manual: return nil
        case .hour: return l.addingTimeInterval(3600)
        case .day: break
        case .week: c.weekday = s.changeWeekday
        }
        return Calendar.current.nextDate(after: l, matching: c, matchingPolicy: .nextTime)
    }

    /// Вызывается раз в минуту и после выхода из сна.
    func tick() {
        guard !busy, let next = nextChange, Date() >= next else { return }
        Task { await changeAll() }
    }

    static func screenKey(_ s: NSScreen) -> String {
        let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return n.map { "\($0.uint32Value)" } ?? s.localizedName
    }

    func changeAll() async {
        guard !busy else { return }
        busy = true; status = "Подбираю фото…"; onChange?()
        defer { busy = false; onChange?() }
        try? fm.createDirectory(at: favorites, withIntermediateDirectories: true)

        var used = Set<String>()
        var lastError: Error?
        var ok = 0
        let screens = NSScreen.screens
        let px = { (sc: NSScreen) in (Int(sc.frame.width * sc.backingScaleFactor), Int(sc.frame.height * sc.backingScaleFactor)) }
        // Одинаковые обои: одно фото под самый большой экран, ставим на все. Иначе — своё фото на каждый экран.
        let groups: [[NSScreen]] = Settings.shared.sameOnAllScreens ? [screens] : screens.map { [$0] }
        for group in groups {
            let tw = group.map { px($0).0 }.max() ?? 0, th = group.map { px($0).1 }.max() ?? 0
            do {
                let (photo, file) = try await fetchOne(tw: tw, th: th, exclude: used)
                for screen in group {
                    try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [
                        .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                        .allowClipping: true,
                    ])
                    current[Self.screenKey(screen)] = PhotoInfo(file: file.path, author: photo.author,
                        authorURL: photo.authorURL?.absoluteString, pageURL: photo.pageURL?.absoluteString,
                        sourceTitle: photo.sourceTitle)
                }
                used.insert(photo.key)
                ok += 1
                if let t = photo.trackURL { track(t, header: photo.authHeader) }
                log("ok \(photo.key) \(photo.width)x\(photo.height) → \(file.lastPathComponent) (экранов: \(group.count))")
            } catch {
                lastError = error
                log("error: \(error.localizedDescription)")
            }
        }
        if ok == 0 {
            // Сюда попадаем, только если перебрали всё (обычно — нет интернета). Повтор скоро и тихо.
            retryAt = Date().addingTimeInterval(120)
            let offline = (lastError as? URLError) != nil
            status = offline ? "Нет связи — повторю через 2 мин" : "Не нашлось фото — повторю через 2 мин"
        } else {
            retryAt = nil
            lastChange = Date()
            status = ""
            save()
            cleanup()
        }
    }

    /// Перебирает пары «тема × источник» в случайном порядке, пока не получится.
    /// Не скачалось одно фото — сразу берёт следующее, источник не отвечает — переходит к другому.
    private func fetchOne(tw: Int, th: Int, exclude: Set<String>) async throws -> (Photo, URL) {
        let s = Settings.shared
        let minW = s.minSize == .screen ? tw : s.minSize.rawValue
        let providers = s.activeProviders
        var lastError: Error = AppError.nothingFound
        var skip = Set<String>()   // источник в этот раз бесполезен (ошибка или все фото мелкие)
        var pairs: [(String, PhotoProvider)] = []
        for _ in 0..<3 {   // три круга по всем сочетаниям
            for q in s.queries { for p in providers where p.handles(q) { pairs.append((q, p)) } }
        }
        var tries = 0
        for (q, p) in pairs.shuffled() where !skip.contains(p.title) {
            tries += 1
            if tries > 25 { break }
            let list: [Photo]
            do { list = try await p.search(query: q, minWidth: minW, targetWidth: tw) } catch {
                lastError = error; skip.insert(p.title)
                log("\(p.title): \(error.localizedDescription)")
                continue
            }
            let good = list.filter {
                $0.width >= minW && Double($0.width) / Double(max($0.height, 1)) >= 1.3
                    && !historySet.contains($0.key) && !exclude.contains($0.key)
            }
            log("\(p.title) «\(q)»: \(list.count) найдено, \(good.count) подходит")
            if good.isEmpty, !list.isEmpty, !list.contains(where: { $0.width >= minW }) { skip.insert(p.title) }
            for photo in good.shuffled().prefix(3) {
                do {
                    let file = try await download(photo, tw: tw, th: th, minW: minW)
                    history.append(photo.key); historySet.insert(photo.key)
                    if history.count > 3000 { history.removeFirst(500); historySet = Set(history) }
                    return (photo, file)
                } catch {
                    lastError = error
                    history.append(photo.key); historySet.insert(photo.key)   // битое не предлагать снова
                    log("\(p.title) \(photo.id): \(error.localizedDescription)")
                }
            }
        }
        throw lastError
    }

    private func download(_ photo: Photo, tw: Int, th: Int, minW: Int) async throws -> URL {
        var r = URLRequest(url: photo.downloadURL, timeoutInterval: 120)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (tmp, resp) = try await URLSession.shared.download(for: r)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw AppError.http(code, photo.sourceTitle) }
        let safeID = photo.id.replacingOccurrences(of: "/", with: "_")
        let dest = folder.appendingPathComponent("\(photo.source)-\(safeID).jpg")
        try await Task.detached { try ImageTool.reencode(tmp, to: dest, tw: tw, th: th, minW: minW) }.value
        return dest
    }

    /// Unsplash требует «отметить скачивание», когда фото реально используется.
    private func track(_ url: URL, header: (String, String)?) {
        var r = URLRequest(url: url)
        if let (k, v) = header { r.setValue(v, forHTTPHeaderField: k) }
        URLSession.shared.dataTask(with: r).resume()
    }

    /// Оставляем keepCount самых свежих наших файлов + текущие обои. Избранное и чужие файлы не трогаем.
    func cleanup() {
        let keep = Set(current.values.map(\.file))
        let files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { f in f.pathExtension == "jpg" && Self.ourPrefixes.contains { f.lastPathComponent.hasPrefix($0) } }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for (i, f) in sorted.enumerated() where i >= Settings.shared.keepCount && !keep.contains(f.path) {
            try? fm.removeItem(at: f)
        }
    }

    /// macOS ставит обои только на текущий рабочий стол (Space). Поэтому при переходе на другой стол
    /// догоняем: если там старая картинка — ставим текущую. Так все столы показывают одно и то же.
    func syncCurrentSpace() {
        for screen in NSScreen.screens {
            guard let info = current[Self.screenKey(screen)], fm.fileExists(atPath: info.file) else { continue }
            let want = URL(fileURLWithPath: info.file)
            if NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL != want.standardizedFileURL {
                try? NSWorkspace.shared.setDesktopImageURL(want, for: screen, options: [
                    .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                    .allowClipping: true,
                ])
            }
        }
    }

    func saveFavorite(screenKey: String) {
        guard let info = current[screenKey] else { return }
        let src = URL(fileURLWithPath: info.file)
        let dst = favorites.appendingPathComponent(src.lastPathComponent)
        try? fm.createDirectory(at: favorites, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: src, to: dst) }
        // Подпись автора рядом с фото — пригодится, если захочется где-то использовать.
        let note = "Фото: \(info.author) — \(info.sourceTitle)\n\(info.pageURL ?? "")\n"
        try? note.write(to: dst.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
        NSWorkspace.shared.activateFileViewerSelecting([dst])
    }

    func isFavorite(screenKey: String) -> Bool {
        guard let info = current[screenKey] else { return false }
        return fm.fileExists(atPath: favorites.appendingPathComponent(URL(fileURLWithPath: info.file).lastPathComponent).path)
    }

    private func log(_ s: String) {
        let logURL = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Oboi.log")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
            if let size = try? fm.attributesOfItem(atPath: logURL.path)[.size] as? Int, size > 1_000_000 {
                try? fm.removeItem(at: logURL)
            }
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}

enum ImageTool {
    /// Уменьшает картинку ровно до размера, нужного экрану (с запасом на обрезку), и сохраняет JPEG.
    /// Так каждое фото занимает 1–3 МБ, а не 10–30 МБ оригинала.
    static func reencode(_ src: URL, to dest: URL, tw: Int, th: Int, minW: Int) throws {
        guard let s = CGImageSourceCreateWithURL(src as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { throw AppError.badImage }
        // Сток мог заявить один размер, а отдать меньше — проверяем реальный файл.
        guard w >= min(minW, tw) * 95 / 100 else { throw AppError.tooSmall(w) }
        let aspect = Double(w) / Double(h)
        let need = max(tw, Int(Double(th) * aspect))
        let maxPix = min(max(w, h), need)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPix,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(s, 0, opts as CFDictionary) else { throw AppError.badImage }
        let tmp = dest.deletingLastPathComponent().appendingPathComponent(".tmp-" + dest.lastPathComponent)
        guard let dst = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw AppError.badImage }
        CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { throw AppError.badImage }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }
}
