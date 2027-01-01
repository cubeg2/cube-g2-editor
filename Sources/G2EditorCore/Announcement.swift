import Foundation

// Krótkie ogłoszenie od autora, pokazywane w edytorze bez wydawania nowej wersji (pomysł
// z 2026-12-16: ankieta i zapowiedź wydania nie miały jak trafić do użytkowników edytora).
// Treść to mały plik JSON na stronie projektu; `{}` albo brak pliku = nie ma ogłoszenia.
// Pobiera się razem ze sprawdzaniem aktualizacji → [[Docs/context/ogloszenia-w-edytorze]].

public struct Announcement: Codable, Equatable, Sendable {
    /// Nowe `id` = nowe ogłoszenie, pokaże się znów. Poprawka literówki zostawia stare `id`.
    public let id: String
    public let title: String
    /// Pogrubienia, linki i „- ” jak w opisie wydania.
    public let text: String
    /// Przycisk: napis i adres. Bez jednego z nich przycisku nie ma.
    public let button: String?
    public let url: URL?
    /// Ostatni dzień pokazywania, „2027-01-31”. Bez daty — do podmiany pliku.
    public let until: String?

    public init(id: String, title: String, text: String, button: String? = nil, url: URL? = nil,
                until: String? = nil)
    {
        self.id = id
        self.title = title
        self.text = text
        self.button = button
        self.url = url
        self.until = until
    }

    /// Adres przycisku — tylko https, żeby plik na stronie nie mógł otworzyć niczego innego.
    public var link: (title: String, url: URL)? {
        guard let button, !button.isEmpty, let url, url.scheme?.lowercased() == "https" else { return nil }
        return (button, url)
    }

    /// Ostatni dzień liczy się cały, według zegara użytkownika.
    public func isCurrent(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let until else { return true }
        let parts = until.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let end = calendar.date(byAdding: .day, value: 1, to: day) else { return true }
        return now < end
    }
}

public enum AnnouncementCheck {
    public static let newsURL = URL(string: "https://cubeg2.github.io/news.json")!

    public enum Result: Equatable, Sendable {
        case found(Announcement)
        /// Strona odpowiedziała i ogłoszenia nie ma — poprzednie znika.
        case empty
        /// Brak sieci albo nieczytelny plik — zostaje to, co było.
        case failed
    }

    public static func parse(_ data: Data) -> Result {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed }
        if object.isEmpty { return .empty }
        guard let news = try? JSONDecoder().decode(Announcement.self, from: data),
              !news.id.isEmpty, !news.title.isEmpty else { return .failed }
        return .found(news)
    }

    public static func fetch(session: URLSession = .shared) async -> Result {
        // `G2_TEST_NEWS_URL` podstawia inny plik (także `file://`) do obejrzenia ogłoszenia
        // przed opublikowaniem.
        let override = ProcessInfo.processInfo.environment["G2_TEST_NEWS_URL"].flatMap(URL.init)
        let request = URLRequest(url: override ?? newsURL, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 15)
        guard let (data, response) = try? await session.data(for: request) else { return .failed }
        switch (response as? HTTPURLResponse)?.statusCode ?? 200 {
        case 200: return parse(data)
        case 404: return .empty
        default: return .failed
        }
    }
}
