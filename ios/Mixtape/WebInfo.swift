import SwiftUI
import Translation

// MARK: - Description d'un vrai projet (prise sur internet par le PC)

/// Traductions françaises des descriptions en anglais, faites une seule fois sur l'iPhone.
@MainActor
final class DescriptionTranslations: ObservableObject {
    static let shared = DescriptionTranslations()
    @Published private(set) var texts: [String: String] = [:]
    private let key = "albumDescriptionTranslations"

    private init() {
        if let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: String] { texts = saved }
    }

    func set(_ french: String, for text: String) {
        texts[Self.stable(text)] = french
        UserDefaults.standard.set(texts, forKey: key)
    }

    static func stable(_ text: String) -> String {
        // Petit résumé stable du texte (hashValue change à chaque lancement de l'app).
        var h: UInt64 = 1469598103934665603
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }
}

/// Description de l'album : celle écrite sur le PC, ou celle de Wikipédia pour un vrai projet
/// (avec sa source en petit, et traduite en français si elle est en anglais).
struct WebAlbumDescription: View {
    @ObservedObject private var translations = DescriptionTranslations.shared
    let album: Album
    let text: String
    let web: LibraryExtras.AlbumInfo?

    private var isEnglish: Bool { web?.descriptionLang == "en" }
    private var french: String? { isEnglish ? translations.texts[DescriptionTranslations.stable(text)] : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AlbumDescription(title: album.title, text: french ?? text)
            if let web, let source = web.descriptionSource {
                let note = isEnglish ? (french != nil ? " · traduit de l'anglais" : " (en anglais)") : ""
                if let link = web.descriptionUrl, let url = URL(string: link) {
                    Link(destination: url) { sourceLabel("Source : \(source)\(note)") }
                } else {
                    sourceLabel("Source : \(source)\(note)")
                }
            }
        }
        .modifier(TranslateDescription(text: text, active: isEnglish && french == nil))
    }

    private func sourceLabel(_ s: String) -> some View {
        Text(s).font(.caption).foregroundStyle(.tertiary)
    }
}

private struct TranslateDescription: ViewModifier {
    let text: String
    let active: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), active {
            content.modifier(TranslateDescriptionTask(text: text))
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct TranslateDescriptionTask: ViewModifier {
    let text: String
    @State private var config: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .onAppear {
                config = TranslationSession.Configuration(source: Locale.Language(identifier: "en"),
                                                          target: Locale.Language(identifier: "fr"))
            }
            .translationTask(config) { session in
                guard let result = try? await session.translate(text) else { return }
                let french = result.targetText
                await MainActor.run { DescriptionTranslations.shared.set(french, for: text) }
            }
    }
}

// MARK: - Mode Gestion : réglage des infos d'internet d'un album

struct WebInfoSection: View {
    let web: ManagedAlbum.Web
    let busy: Bool
    let hasOwnDescription: Bool
    let setMode: (String) -> Void
    let retry: () -> Void

    private var statusText: (String, String, Color) {
        if web.mode == "perso" { return ("Projet perso : rien d'internet", "person.fill", .secondary) }
        switch web.status {
        case "vrai": return ("Vrai projet trouvé", "checkmark.seal.fill", .green)
        case "inconnu": return ("Pas trouvé sur internet", "questionmark.circle", .secondary)
        default: return ("Recherche en cours sur le PC…", "clock", .secondary)
        }
    }

    var body: some View {
        Section {
            HStack {
                Label(statusText.0, systemImage: statusText.1).foregroundStyle(statusText.2)
                Spacer()
                if busy { ProgressView() }
            }
            if web.mode != "perso", web.status == "vrai" {
                if let title = web.title {
                    LabeledContent("Trouvé sous le nom", value: title + (web.date.map { $0.isEmpty ? "" : " (\($0.prefix(4)))" } ?? ""))
                }
                LabeledContent("Description", value: web.description
                               ? (hasOwnDescription ? "la tienne passe avant" : (web.descriptionSource ?? "oui"))
                               : "aucune page trouvée")
                LabeledContent("Beatmakers", value: web.producers > 0
                               ? "\(web.producers) son\(web.producers > 1 ? "s" : "")"
                               : (web.albumProducers.isEmpty ? "aucun noté" : joinNames(web.albumProducers)))
            }
            Picker("Type", selection: Binding(get: { web.mode }, set: { setMode($0) })) {
                Text("Auto").tag("auto")
                Text("Vrai").tag("vrai")
                Text("Perso").tag("perso")
            }
            .pickerStyle(.segmented)
            .disabled(busy)
            Button {
                retry()
            } label: {
                Label("Relancer la recherche", systemImage: "arrow.clockwise")
            }
            .disabled(busy || web.mode == "perso")
        } header: {
            Text("Infos d'internet")
        } footer: {
            Text("Auto : description et beatmakers ajoutés seulement si l'album existe vraiment (même titre, même artiste, mêmes sons). Vrai : force la recherche même si les sons diffèrent. Perso : jamais rien d'internet.")
        }
    }
}
