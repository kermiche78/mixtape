import Foundation

struct Track: Identifiable, Codable, Hashable {
    let id: String
    var title: String
    var artist: String
    var album: String
    var trackNumber: Int?
    var duration: Double
    var ext: String
    var hasCover: Bool
    var createdAt: Double
    var updatedAt: Double
    /// Titre tel qu'il est sur le serveur (avec la date), quand l'app l'a raccourci pour l'affichage.
    var originalTitle: String? = nil

    /// Titre complet, date comprise (pour lire la date de sortie et pour modifier le son).
    var fullTitle: String { originalTitle ?? title }

    /// Copie du son avec la date retirée du titre affiché : « Bandana (2014) » → « Bandana ».
    func cleaned() -> Track {
        var t = self
        let full = fullTitle
        let short = Track.stripCredits(ReleaseDate.strip(from: full))
        t.title = short
        t.originalTitle = short == full ? nil : full
        return t
    }

    /// Enlève du titre affiché « (Prod. By Money Beatz) » (le producteur s'affiche en dessous) et « (DatPiff Exclusive) ».
    static func stripCredits(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: #"\(?\s*datpiff(\.com)?\s+exclusive\s*\)?"#, with: " ",
                                   options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"[\(\[]?\s*\b(prod(uced)?)\b\.?\s*(by\b)?\.?\s*:?\s*[^\(\)\[\]|]+?\s*([\)\]]|$|(?=[\(\[|]))"#,
                                   with: " ", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " -–|"))
        return t.isEmpty ? s : t
    }

    var displayArtist: String { artist.isEmpty ? "Artiste inconnu" : artist }

    /// Un son sans album est rangé comme un single, à la manière d'Apple Music.
    var albumKey: String {
        album.isEmpty ? "single:\(id)" : "album:\(album.lowercased())"
    }

    var displayAlbum: String { album.isEmpty ? "\(title) - Single" : album }
    /// Nom de l'album à afficher, sans la date.
    var shownAlbum: String { album.isEmpty ? "\(title) - Single" : ReleaseDate.strip(from: album) }
}

/// Infos en plus envoyées par le serveur : descriptions et crédits d'albums, photos d'artistes.
struct LibraryExtras: Codable {
    struct AlbumInfo: Codable {
        let artist: String; let album: String; let description: String; var credits: String?
        /// Description prise sur internet (vrai projet) : sa source, son lien et sa langue.
        var descriptionSource: String?; var descriptionUrl: String?; var descriptionLang: String?
        /// Sons bonus (édition Deluxe ajoutée à l'album) et le nom de cette édition.
        var bonusTrackIds: [String]?; var bonusTitle: String?
    }
    struct ArtistInfo: Codable { let name: String; let photoVersion: Int }
    var albums: [AlbumInfo]
    var artists: [ArtistInfo]
    /// Sons qui ont un clip vidéo sur le PC.
    var clips: [String]?
    /// Sons dont l'album a une pochette animée (avec sa version, pour savoir quand la retélécharger).
    var animatedCovers: [String: Int]?
}

struct Album: Identifiable, Hashable {
    let id: String
    let name: String
    let artist: String
    let tracks: [Track]
    let isSingle: Bool
    /// Date de sortie trouvée dans le nom de l'album ou dans les titres de ses sons.
    var releaseDate: ReleaseDate? = nil

    var coverTrack: Track? { tracks.first(where: { $0.hasCover }) ?? tracks.first }
    /// Nom affiché, sans la date : « Barter 16 (2023) » → « Barter 16 ». Un single prend le titre du son.
    var title: String { isSingle ? (tracks.first?.title ?? name) : ReleaseDate.strip(from: name) }
    var totalDuration: Double { tracks.reduce(0) { $0 + $1.duration } }
    var latestAdded: Double { tracks.map(\.createdAt).max() ?? 0 }
}

struct Artist: Identifiable, Hashable {
    var id: String { name.lowercased() }
    let name: String
    let tracks: [Track]
    let albums: [Album]
    var coverTrack: Track? { tracks.first(where: { $0.hasCover }) ?? tracks.first }
}

struct Playlist: Identifiable, Codable, Hashable {
    let id: String
    var name: String
    var trackIds: [String]
    var createdAt: Double
    var updatedAt: Double
}

enum LibrarySection: String, Hashable, CaseIterable, Identifiable {
    case favorites = "Favoris"
    case favoriteAlbums = "Albums favoris"
    case playlists = "Playlists"
    case artists = "Artistes"
    case albums = "Albums"
    case songs = "Morceaux"
    case downloads = "Téléchargements"
    case history = "Historique"
    case replay = "Mixtape Replay"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .favorites: return "heart"
        case .favoriteAlbums: return "heart.square"
        case .playlists: return "music.note.list"
        case .artists: return "music.mic"
        case .albums: return "square.stack"
        case .songs: return "music.note"
        case .downloads: return "arrow.down.circle"
        case .history: return "clock.arrow.circlepath"
        case .replay: return "chart.bar.fill"
        }
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

func formatTotal(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes < 60 { return "\(minutes) minute\(minutes > 1 ? "s" : "")" }
    let h = minutes / 60, m = minutes % 60
    return m == 0 ? "\(h) h" : "\(h) h \(m) min"
}

// MARK: - Recherche dans une liste (sans tenir compte des accents ni des majuscules)

private func folded(_ s: String) -> String {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
}

extension Track {
    func matchesSearch(_ query: String) -> Bool {
        let q = folded(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return true }
        return folded(title).contains(q) || folded(artist).contains(q) || folded(album).contains(q)
    }
}

extension Album {
    func matchesSearch(_ query: String) -> Bool {
        let q = folded(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return true }
        return folded(name).contains(q) || folded(artist).contains(q)
            || tracks.contains { folded($0.title).contains(q) }
    }
}

/// Date de sortie lue dans un nom de son ou d'album :
/// « Titre (2014) », « Titre [2014] », « Titre - 2014 », « 2014-05-12 », « 12/05/2014 », « 12 mai 2014 »…
struct ReleaseDate: Hashable, Comparable {
    let year: Int
    var month: Int? = nil
    var day: Int? = nil

    /// 0 = année seule, 1 = mois et année, 2 = date complète.
    var precision: Int { day != nil ? 2 : (month != nil ? 1 : 0) }

    static func < (a: ReleaseDate, b: ReleaseDate) -> Bool {
        (a.year, a.month ?? 0, a.day ?? 0) < (b.year, b.month ?? 0, b.day ?? 0)
    }

    /// « 12 mai 2014 », « mai 2014 » ou « 2014 ».
    var label: String {
        guard let month = month else { return String(year) }
        let names = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet",
                     "août", "septembre", "octobre", "novembre", "décembre"]
        let m = names[month - 1]
        if let day = day { return "\(day == 1 ? "1er" : String(day)) \(m) \(year)" }
        return "\(m) \(year)"
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static let iso = regex(#"(?<!\d)((?:19|20)\d{2})[-./_](\d{1,2})[-./_](\d{1,2})(?!\d)"#)
    private static let european = regex(#"(?<!\d)(\d{1,2})[-./_](\d{1,2})[-./_]((?:19|20)\d{2})(?!\d)"#)
    private static let written = regex(#"(?<!\d)(\d{1,2})(?:er)?\s+(janv|févr|fevr|mars|avr|mai|juin|juil|août|aout|sept|oct|nov|déc|dec|jan|feb|mar|apr|may|jun|jul|aug|sep)[a-zéû]*\.?\s+((?:19|20)\d{2})(?!\d)"#)
    private static let bracketYear = regex(#"[\(\[\{]\s*((?:19|20)\d{2})\s*[\)\]\}]"#)
    private static let trailingYear = regex(#"[_\-–—|•·]\s*((?:19|20)\d{2})\s*$"#)
    private static let leadingYear = regex(#"^\s*((?:19|20)\d{2})\s*[_\-–—|•·]"#)
    private static let anyYear = regex(#"(?<!\d)((?:19|20)\d{2})(?!\d)"#)

    // Mêmes formats, sans groupes, pour retirer la date d'un titre.
    private static let fullDatePattern = #"(?:(?:19|20)\d{2}[-./_]\d{1,2}[-./_]\d{1,2}|\d{1,2}[-./_]\d{1,2}[-./_](?:19|20)\d{2}|\d{1,2}(?:er)?\s+(?:janv|févr|fevr|mars|avr|mai|juin|juil|août|aout|sept|oct|nov|déc|dec|jan|feb|mar|apr|may|jun|jul|aug|sep)[a-zéû]*\.?\s+(?:19|20)\d{2})"#
    private static let datePattern = #"(?:"# + fullDatePattern + #"|(?:19|20)\d{2})"#
    private static let stripPatterns: [NSRegularExpression] = [
        regex(#"\s*[\(\[\{]\s*"# + datePattern + #"\s*[\)\]\}]"#),
        regex(#"\s*[_\-–—|•·]\s*"# + datePattern + #"(?!\d)\s*$"#),
        regex(#"^\s*(?<!\d)"# + datePattern + #"\s*[_\-–—|•·]\s*"#),
        regex(#"\s*(?<!\d)"# + fullDatePattern + #"(?!\d)"#),
    ]

    /// Retire la date d'un titre. Si le titre n'est qu'une date, on le garde tel quel.
    static func strip(from text: String) -> String {
        var out = text
        for re in stripPatterns {
            let ns = out as NSString
            out = re.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        out = out.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? text : out
    }

    private static let monthPrefixes: [(String, Int)] = [
        ("janv", 1), ("jan", 1), ("févr", 2), ("fevr", 2), ("feb", 2), ("mars", 3), ("mar", 3),
        ("avr", 4), ("apr", 4), ("mai", 5), ("may", 5), ("juin", 6), ("jun", 6), ("juil", 7), ("jul", 7),
        ("août", 8), ("aout", 8), ("aug", 8), ("sept", 9), ("sep", 9), ("oct", 10), ("nov", 11),
        ("déc", 12), ("dec", 12),
    ]

    private static func groups(_ re: NSRegularExpression, _ text: String) -> [String]? {
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    private static func valid(_ y: Int, _ m: Int, _ d: Int) -> ReleaseDate? {
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        return ReleaseDate(year: y, month: m, day: d)
    }

    /// Cherche une date dans un texte. `loose` accepte aussi une année seule n'importe où
    /// (pratique pour les noms de dossiers d'albums, trop risqué pour les titres de sons).
    static func find(in text: String, loose: Bool = false) -> ReleaseDate? {
        if let g = groups(iso, text), let y = Int(g[0]), let m = Int(g[1]), let d = Int(g[2]), let r = valid(y, m, d) { return r }
        if let g = groups(european, text), let d = Int(g[0]), let m = Int(g[1]), let y = Int(g[2]), let r = valid(y, m, d) { return r }
        if let g = groups(written, text), let d = Int(g[0]), let y = Int(g[2]) {
            let word = g[1].lowercased()
            if let m = monthPrefixes.first(where: { word.hasPrefix($0.0) })?.1, let r = valid(y, m, d) { return r }
        }
        for re in [bracketYear, trailingYear, leadingYear] + (loose ? [anyYear] : []) {
            if let g = groups(re, text), let y = Int(g[0]) { return ReleaseDate(year: y) }
        }
        return nil
    }

    /// Date d'un album : celle du nom du dossier et celles des titres de ses sons.
    /// On garde la plus précise, puis la plus fréquente.
    static func forAlbum(name: String, tracks: [Track]) -> ReleaseDate? {
        var candidates = tracks.compactMap { find(in: $0.fullTitle) }
        if let fromName = find(in: name, loose: true) { candidates.append(fromName) }
        guard !candidates.isEmpty else { return nil }
        let counts = Dictionary(candidates.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.max { a, b in
            a.key.precision != b.key.precision ? a.key.precision < b.key.precision : a.value < b.value
        }?.key
    }
}
