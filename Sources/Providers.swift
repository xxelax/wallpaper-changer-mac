import Foundation

struct Photo {
    let source: String        // "pexels" | "pixabay" | "nasa" | "wikimedia" | "wallhaven"
    let sourceTitle: String   // "Unsplash" …
    let id: String
    let width: Int            // ширина, которую реально получим
    let height: Int
    let downloadURL: URL
    let pageURL: URL?
    let author: String
    let authorURL: URL?
    let trackURL: URL?        // Unsplash: обязательно «отметить скачивание»
    var authHeader: (String, String)? = nil
    var key: String { "\(source)-\(id)" }
}

protocol PhotoProvider {
    var title: String { get }
    /// Подходит ли источник для этой темы (NASA — только космос).
    func handles(_ query: String) -> Bool
    func search(query: String, minWidth: Int, targetWidth: Int) async throws -> [Photo]
}
extension PhotoProvider { func handles(_ query: String) -> Bool { true } }

enum AppError: LocalizedError {
    case http(Int, String)
    case nothingFound
    case badImage
    case tooSmall(Int)
    var errorDescription: String? {
        switch self {
        case .http(401, let s), .http(403, let s): return "\(s): неверный ключ или нет доступа"
        case .http(429, let s): return "\(s): исчерпан лимит запросов, попробую позже"
        case .http(let c, let s): return "\(s): ошибка сервера (\(c))"
        case .nothingFound: return "не нашла подходящих фото (попробуй другие темы или меньший размер)"
        case .badImage: return "скачанный файл не картинка"
        case .tooSmall(let w): return "фото оказалось меньше заявленного (\(w) px), беру другое"
        }
    }
}

let userAgent = "Oboi/0.1 (macOS wallpaper app)"

func fetchJSON(_ url: URL, headers: [String: String] = [:], name: String) async throws -> Any {
    var r = URLRequest(url: url, timeoutInterval: 30)
    r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
    let (data, resp) = try await URLSession.shared.data(for: r)
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200 else { throw AppError.http(code, name) }
    return try JSONSerialization.jsonObject(with: data)
}

private func url(_ s: String?) -> URL? { s.flatMap { URL(string: $0) } }

// MARK: Pixabay — https://pixabay.com/api/docs/
// Обычный ключ отдаёт картинку максимум 1280 px (largeImageURL). Full HD и оригиналы —
// только после одобрения «full API access» (бесплатно, по заявке в Pixabay).
struct Pixabay: PhotoProvider {
    let key: String
    var title: String { "Pixabay" }

    func search(query: String, minWidth: Int, targetWidth: Int) async throws -> [Photo] {
        var c = URLComponents(string: "https://pixabay.com/api/")!
        c.queryItems = [.init(name: "key", value: key), .init(name: "q", value: query),
                        .init(name: "image_type", value: "photo"), .init(name: "orientation", value: "horizontal"),
                        .init(name: "min_width", value: String(minWidth)), .init(name: "safesearch", value: "true"),
                        .init(name: "per_page", value: "50"), .init(name: "page", value: String(Int.random(in: 1...3)))]
        let json = try await fetchJSON(c.url!, name: title)
        guard let arr = (json as? [String: Any])?["hits"] as? [[String: Any]] else { return [] }
        return arr.compactMap { p in
            guard let id = p["id"] as? Int, let ow = p["imageWidth"] as? Int, let oh = p["imageHeight"] as? Int else { return nil }
            // Берём самый большой доступный вариант и честно считаем его реальную ширину.
            let (link, w): (String?, Int) = {
                if let s = p["imageURL"] as? String { return (s, ow) }
                if let s = p["fullHDURL"] as? String { return (s, min(ow, 1920)) }
                return (p["largeImageURL"] as? String, min(ow, 1280))
            }()
            guard let dl = url(link) else { return nil }
            let h = Int(Double(w) * Double(oh) / Double(max(ow, 1)))
            let user = p["user"] as? String ?? "неизвестен"
            let uid = p["user_id"] as? Int ?? 0
            return Photo(source: "pixabay", sourceTitle: title, id: String(id), width: w, height: h, downloadURL: dl,
                         pageURL: url(p["pageURL"] as? String), author: user,
                         authorURL: URL(string: "https://pixabay.com/users/\(user)-\(uid)/"), trackURL: nil)
        }
    }
}

// MARK: Избранное Wikimedia Commons — без ключа, свободные лицензии.
// Только «Featured pictures»: снимки, отобранные голосованием сообщества (обычно 4000–6000 px).
struct WikimediaFeatured: PhotoProvider {
    var title: String { "Wikimedia" }

    func search(query: String, minWidth: Int, targetWidth: Int) async throws -> [Photo] {
        var c = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"),
                        .init(name: "generator", value: "search"),
                        .init(name: "gsrsearch", value: "\(query) incategory:Featured_pictures_on_Wikimedia_Commons filetype:bitmap"),
                        .init(name: "gsrnamespace", value: "6"), .init(name: "gsrlimit", value: "50"),
                        .init(name: "gsroffset", value: String([0, 0, 50, 100].randomElement()!)),
                        .init(name: "prop", value: "imageinfo"), .init(name: "iiprop", value: "size|url|extmetadata"),
                        .init(name: "iiextmetadatafilter", value: "Artist|ObjectName"),
                        .init(name: "iiurlwidth", value: String(targetWidth))]
        let json = try await fetchJSON(c.url!, name: title)
        let pages = ((json as? [String: Any])?["query"] as? [String: Any])?["pages"] as? [String: [String: Any]] ?? [:]
        return pages.values.compactMap { p in
            guard let ii = (p["imageinfo"] as? [[String: Any]])?.first,
                  let w = ii["width"] as? Int, let h = ii["height"] as? Int,
                  let dl = url((ii["thumburl"] as? String) ?? (ii["url"] as? String)),
                  let pid = p["pageid"] as? Int else { return nil }
            let meta = ii["extmetadata"] as? [String: [String: Any]]
            let artist = (meta?["Artist"]?["value"] as? String).map(stripHTML) ?? "автор на странице фото"
            return Photo(source: "wikimedia", sourceTitle: title, id: String(pid), width: w, height: h, downloadURL: dl,
                         pageURL: url(ii["descriptionurl"] as? String), author: artist.isEmpty ? "автор на странице фото" : artist,
                         authorURL: nil, trackURL: nil)
        }
    }

    private func stripHTML(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(t.split(separator: "\n").first ?? "").prefix(60).description
    }
}

// MARK: Wallhaven — сайт обоев, без ключа (https://wallhaven.cc/help/api).
// Права на фото там не проверяются → ТОЛЬКО для личного использования. При раздаче приложения — выключить.
struct Wallhaven: PhotoProvider {
    var title: String { "Wallhaven" }

    func search(query: String, minWidth: Int, targetWidth: Int) async throws -> [Photo] {
        var c = URLComponents(string: "https://wallhaven.cc/api/v1/search")!
        let minH = minWidth * 10 / 16
        c.queryItems = [.init(name: "q", value: query),
                        .init(name: "categories", value: "100"),      // только «general», без аниме и людей
                        .init(name: "purity", value: "100"),          // только безопасное
                        .init(name: "atleast", value: "\(minWidth)x\(minH)"),
                        .init(name: "ratios", value: "16x9,16x10,3x2,4x3"),
                        .init(name: "sorting", value: "favorites"),
                        .init(name: "page", value: String(Int.random(in: 1...3)))]
        let json = try await fetchJSON(c.url!, name: title)
        guard let arr = (json as? [String: Any])?["data"] as? [[String: Any]] else { return [] }
        return arr.compactMap { p in
            guard let id = p["id"] as? String, let w = p["dimension_x"] as? Int, let h = p["dimension_y"] as? Int,
                  let dl = url(p["path"] as? String) else { return nil }
            let src = (p["source"] as? String) ?? ""
            let host = URL(string: src)?.host?.replacingOccurrences(of: "www.", with: "")
            return Photo(source: "wallhaven", sourceTitle: title, id: id, width: w, height: h, downloadURL: dl,
                         pageURL: url(p["url"] as? String), author: host.map { "источник \($0)" } ?? "автор неизвестен",
                         authorURL: url(src), trackURL: nil)
        }
    }
}

// MARK: NASA Image Library — без ключа, общественное достояние (https://images.nasa.gov)
// Только космические темы. Размер узнаём из metadata.json до скачивания (у многих снимков его нет — такие пропускаем).
// Широких снимков от 2880 px там ~5%, поэтому проверяем до 80 штук параллельно (маленькие JSON).
struct NASA: PhotoProvider {
    var title: String { "NASA" }
    static let spaceWords = ["galaxy", "nebula", "space", "stars", "planet", "cosmos", "universe"]
    // Запросы, где почти нет фото людей и пресс-конференций — только снимки телескопов.
    static let queries = ["nebula", "galaxy", "hubble galaxy", "webb nebula", "star forming region", "supernova remnant"]
    // Снимок должен быть про объекты в космосе, а не про людей, залы управления и схемы.
    static let mustWords = ["nebula", "galaxy", "galaxies", "cluster", "supernova", "star-forming", "star forming", "stellar", "cosmic"]
    static let badWords = ["team", "engineer", "control", "press", "briefing", "launch", "celebrat", "award", "astronaut",
                           "facility", "operations", "staff", "scientist", "conference", "model", "illustration", "artist",
                           "concept", "diagram", "chart", "graphic", "animation", "rendering"]

    func handles(_ query: String) -> Bool {
        let q = query.lowercased()
        return Self.spaceWords.contains { q.contains($0) }
    }

    func search(query: String, minWidth: Int, targetWidth: Int) async throws -> [Photo] {
        var c = URLComponents(string: "https://images-api.nasa.gov/search")!
        c.queryItems = [.init(name: "q", value: Self.queries.randomElement()!), .init(name: "media_type", value: "image"),
                        .init(name: "page_size", value: "100")]
        let json = try await fetchJSON(c.url!, name: title)
        let items = ((json as? [String: Any])?["collection"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        let candidates: [(String, String)] = items.shuffled().compactMap { it -> (String, String)? in
            guard let data = (it["data"] as? [[String: Any]])?.first, let id = data["nasa_id"] as? String else { return nil }
            let text = ((data["title"] as? String ?? "") + " " + String((data["description"] as? String ?? "").prefix(400)) + " "
                        + ((data["keywords"] as? [String]) ?? []).joined(separator: " ")).lowercased()
            guard Self.mustWords.contains(where: text.contains), !Self.badWords.contains(where: text.contains) else { return nil }
            return (id, (data["secondary_creator"] as? String) ?? (data["photographer"] as? String) ?? "NASA")
        }.prefix(80).map { $0 }
        return await withTaskGroup(of: Photo?.self) { group in
            for (id, author) in candidates {
                group.addTask {
                    guard let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                          let metaURL = URL(string: "https://images-assets.nasa.gov/image/\(enc)/metadata.json"),
                          let meta = try? await fetchJSON(metaURL, name: "NASA") as? [String: Any],
                          let w = meta["File:ImageWidth"] as? Int, let h = meta["File:ImageHeight"] as? Int,
                          w >= minWidth, Double(w) / Double(max(h, 1)) >= 1.3,
                          let dl = URL(string: "https://images-assets.nasa.gov/image/\(enc)/\(enc)~orig.jpg") else { return nil }
                    return Photo(source: "nasa", sourceTitle: "NASA", id: id, width: w, height: h, downloadURL: dl,
                                 pageURL: URL(string: "https://images.nasa.gov/details/\(enc)"),
                                 author: author, authorURL: nil, trackURL: nil)
                }
            }
            var out: [Photo] = []
            for await p in group { if let p { out.append(p) } }
            return out
        }
    }
}
