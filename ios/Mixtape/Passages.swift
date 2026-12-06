import AVFoundation
import SwiftUI

// MARK: - Passage préféré
//
// Pour chaque son, tu peux garder seulement le passage que tu aimes (début → fin).
// Les passages sont gardés sur le PC (dans la sauvegarde de Mixtape) et récupérés au lancement,
// donc on les retrouve sur tous les appareils reliés au serveur.

struct FavoritePassage: Codable, Equatable {
    var start: Double
    var end: Double
    /// true : c'est le passage qui se lance par défaut. false : le son entier (le passage reste gardé).
    var preferPassage: Bool = true
    var updatedAt: Double = Date().timeIntervalSince1970
    /// Passage supprimé (gardé quelques infos pour que la suppression arrive aussi sur les autres appareils).
    var deleted: Bool = false

    var length: Double { max(end - start, 0) }
}

@MainActor
final class PassageStore: ObservableObject {
    static let shared = PassageStore()
    static let defaultsKey = "favoritePassages"

    @Published private(set) var all: [String: FavoritePassage] = [:]
    private weak var library: LibraryStore?

    private init() { reload() }

    func attach(library: LibraryStore) { self.library = library }

    /// Passage enregistré pour ce son (nil si aucun).
    func passage(for trackId: String) -> FavoritePassage? {
        guard let p = all[trackId], !p.deleted, p.length >= 1 else { return nil }
        return p
    }

    func save(_ passage: FavoritePassage, for trackId: String) {
        var p = passage
        p.deleted = false
        p.updatedAt = Date().timeIntervalSince1970
        all[trackId] = p
        persist()
        pushToPC()
    }

    func remove(trackId: String) {
        guard var p = all[trackId] else { return }
        p.deleted = true
        p.updatedAt = Date().timeIntervalSince1970
        all[trackId] = p
        persist()
        pushToPC()
    }

    func setPreferPassage(_ on: Bool, for trackId: String) {
        guard var p = passage(for: trackId) else { return }
        p.preferPassage = on
        save(p, for: trackId)
    }

    /// Relit ce qui est gardé sur l'iPhone (après une restauration de la sauvegarde).
    func reload() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let saved = try? JSONDecoder().decode([String: FavoritePassage].self, from: data) else { return }
        all = saved
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
    }

    /// Envoie les passages sur le PC (avec le reste de la sauvegarde).
    private func pushToPC() {
        let api = library?.api
        Task {
            // Petite attente : si plusieurs changements arrivent d'un coup, un seul envoi suffit.
            try? await Task.sleep(for: .seconds(1))
            await BackupManager.shared.upload(api: api)
        }
    }

    /// Récupère les passages gardés sur le PC et les mélange avec ceux de l'iPhone (le plus récent gagne).
    func syncFromPC() async {
        guard let api = library?.api, let data = try? await api.getBackup() else { return }
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let saved = root?["data"] as? [String: Any]
        var remote: [String: FavoritePassage] = [:]
        if let wrapped = saved?[Self.defaultsKey] as? [String: Any],
           let b64 = wrapped["__data"] as? String,
           let raw = Data(base64Encoded: b64),
           let decoded = try? JSONDecoder().decode([String: FavoritePassage].self, from: raw) {
            remote = decoded
        }
        var merged = all
        for (id, p) in remote {
            if let mine = merged[id], mine.updatedAt >= p.updatedAt { continue }
            merged[id] = p
        }
        let localIsNewer = all.contains { id, mine in (remote[id]?.updatedAt ?? 0) < mine.updatedAt }
        if merged != all {
            all = merged
            persist()
        }
        if localIsNewer { pushToPC() }
    }
}

// MARK: - Écran « Passage préféré »

struct PassageEditorSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = PassageStore.shared
    let track: Track

    @State private var start: Double = 0
    @State private var end: Double = 0
    @State private var preferPassage = true
    @State private var bars: [Float] = []
    @State private var loaded = false
    @StateObject private var preview = PassagePreview()

    private var total: Double { max(track.duration, 1) }
    private let minLength: Double = 3

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 12) {
                        ArtworkView(url: library.coverURL(track), cornerRadius: 6, placeholderSeed: track.albumKey)
                            .frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.headline).lineLimit(2)
                            Text(track.displayArtist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Délimiter le passage").font(.headline)
                        PassageRangeEditor(bars: bars, total: total, minLength: minLength,
                                           start: $start, end: $end, playhead: preview.isPlaying ? preview.time : nil)
                            .frame(height: 64)
                        HStack(alignment: .top) {
                            timeBox("Début", value: start, align: .leading) { delta in
                                start = min(max(start + delta, 0), end - minLength)
                            }
                            Spacer()
                            VStack(spacing: 2) {
                                Text("Durée").font(.caption).foregroundStyle(.secondary)
                                Text(formatPrecise(end - start)).font(.subheadline.monospacedDigit())
                            }
                            Spacer()
                            timeBox("Fin", value: end, align: .trailing) { delta in
                                end = max(min(end + delta, total), start + minLength)
                            }
                        }
                        Text("Glisse les poignées, puis affine avec − et + (une demi-seconde).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Button {
                        if preview.isPlaying { preview.stop() } else { previewPassage() }
                    } label: {
                        Label(preview.isPlaying ? "Arrêter la pré-écoute" : "Pré-écoute du passage",
                              systemImage: preview.isPlaying ? "stop.fill" : "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(Color.accentPink)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lire en priorité").font(.headline)
                        Picker("Lire en priorité", selection: $preferPassage) {
                            Text("Le passage").tag(true)
                            Text("Le son entier").tag(false)
                        }
                        .pickerStyle(.segmented)
                        Text(preferPassage
                             ? "Partout (album, playlist, son seul), seul le passage est joué. Tu peux écouter le son en entier une fois depuis le menu « … » ou la file « À suivre »."
                             : "Le son passe en entier. Ton passage reste gardé : tu peux le lancer une fois depuis le menu « … » ou la file « À suivre ».")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if store.passage(for: track.id) != nil {
                        Button(role: .destructive) {
                            preview.stop()
                            store.remove(trackId: track.id)
                            player.passageDidChange(for: track.id)
                            dismiss()
                        } label: {
                            Label("Retirer le passage préféré", systemImage: "trash").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(20)
            }
            .navigationTitle("Passage préféré")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { preview.stop(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        preview.stop()
                        store.save(FavoritePassage(start: start, end: end, preferPassage: preferPassage), for: track.id)
                        player.passageDidChange(for: track.id)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(Color.accentPink)
        .onAppear(perform: setup)
        .onDisappear { preview.stop() }
        .task { bars = await Waveform.bars(for: track, count: 70) }
        .presentationDetents([.large])
    }

    private func setup() {
        guard !loaded else { return }
        loaded = true
        if let p = store.passage(for: track.id) {
            start = p.start
            end = min(p.end, total)
            preferPassage = p.preferPassage
        } else if player.current?.id == track.id, player.currentTime > 1 {
            // Nouveau passage : on part de là où tu en es dans le son.
            start = min(player.currentTime, max(total - 30, 0))
            end = min(start + 30, total)
        } else {
            start = min(total * 0.3, max(total - 30, 0))
            end = min(start + 30, total)
        }
    }

    private func previewPassage() {
        guard let url = player.sourceURL(for: track) else { return }
        if player.isPlaying { player.pause() }
        preview.play(url: url, from: start, to: end)
    }

    private func timeBox(_ title: String, value: Double, align: HorizontalAlignment,
                         nudge: @escaping (Double) -> Void) -> some View {
        VStack(alignment: align, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(formatPrecise(value)).font(.title3.monospacedDigit().weight(.semibold))
            HStack(spacing: 6) {
                nudgeButton("minus") { nudge(-0.5) }
                nudgeButton("plus") { nudge(0.5) }
            }
        }
    }

    private func nudgeButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .frame(width: 34, height: 28)
                .background(.quaternary, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Temps avec un dixième de seconde (ex. 2:36.1).
func formatPrecise(_ seconds: Double) -> String {
    let s = max(seconds, 0)
    let m = Int(s) / 60
    let rest = s - Double(m * 60)
    return String(format: "%d:%04.1f", m, rest)
}

/// Onde du son avec deux poignées roses pour choisir le début et la fin.
struct PassageRangeEditor: View {
    let bars: [Float]
    let total: Double
    let minLength: Double
    @Binding var start: Double
    @Binding var end: Double
    var playhead: Double?

    @State private var dragStartOrigin: Double?
    @State private var dragEndOrigin: Double?

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let x0 = CGFloat(start / total) * w
            let x1 = CGFloat(end / total) * w
            ZStack(alignment: .leading) {
                // Onde
                HStack(alignment: .center, spacing: 2) {
                    ForEach(Array(displayBars.enumerated()), id: \.offset) { i, v in
                        let pos = (Double(i) + 0.5) / Double(max(displayBars.count, 1)) * total
                        Capsule()
                            .fill(pos >= start && pos <= end ? Color.accentPink : Color.secondary.opacity(0.45))
                            .frame(height: max(4, CGFloat(v) * geo.size.height * 0.85))
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: geo.size.height)

                // Cadre du passage
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.accentPink, lineWidth: 2)
                    .frame(width: max(x1 - x0, 2), height: geo.size.height)
                    .offset(x: x0)
                    .allowsHitTesting(false)

                if let playhead {
                    Rectangle()
                        .fill(Color.primary)
                        .frame(width: 2, height: geo.size.height)
                        .offset(x: CGFloat(playhead / total) * w - 1)
                        .allowsHitTesting(false)
                }

                handle(height: geo.size.height)
                    .offset(x: x0 - 22)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let origin = dragStartOrigin ?? start
                            dragStartOrigin = origin
                            let v = origin + Double(g.translation.width / w) * total
                            start = min(max(v, 0), end - minLength)
                        }
                        .onEnded { _ in dragStartOrigin = nil })
                    .accessibilityLabel("Début du passage")

                handle(height: geo.size.height)
                    .offset(x: x1 - 22)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let origin = dragEndOrigin ?? end
                            dragEndOrigin = origin
                            let v = origin + Double(g.translation.width / w) * total
                            end = max(min(v, total), start + minLength)
                        }
                        .onEnded { _ in dragEndOrigin = nil })
                    .accessibilityLabel("Fin du passage")
            }
        }
        .sensoryFeedback(.selection, trigger: Int(start))
        .sensoryFeedback(.selection, trigger: Int(end))
    }

    private var displayBars: [Float] { bars.isEmpty ? Array(repeating: 0.3, count: 70) : bars }

    /// Poignée : un trait rose bien visible, avec une large zone à toucher autour.
    private func handle(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color.accentPink)
            .frame(width: 6, height: height + 10)
            .overlay(RoundedRectangle(cornerRadius: 1).fill(.white).frame(width: 2, height: 18))
            .frame(width: 44, height: height + 10)
            .contentShape(Rectangle())
    }
}

/// Petit lecteur séparé pour la pré-écoute (le lecteur principal est mis en pause).
@MainActor
final class PassagePreview: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var time: Double = 0
    private var player: AVPlayer?
    private var observer: Any?
    private var endObserver: NSObjectProtocol?

    func play(url: URL, from start: Double, to end: Double) {
        stop()
        let item = AVPlayerItem(url: url)
        item.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
        let p = AVPlayer(playerItem: item)
        player = p
        try? AVAudioSession.sharedInstance().setActive(true)
        p.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in p.play() }
        }
        time = start
        isPlaying = true
        observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] t in
            Task { @MainActor in self?.time = t.seconds.isFinite ? t.seconds : 0 }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }

    func stop() {
        if let observer, let player { player.removeTimeObserver(observer) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        observer = nil
        endObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
    }
}

/// Onde du son : la vraie si le son est téléchargé sur l'iPhone, sinon un dessin stable propre à chaque son.
enum Waveform {
    static func bars(for track: Track, count: Int) async -> [Float] {
        if let url = await MainActor.run(body: { DownloadManager.shared.localURL(for: track) }),
           let real = await Task.detached(priority: .userInitiated, operation: { Waveform.read(url: url, count: count) }).value,
           !real.isEmpty {
            return real
        }
        return pseudo(seed: track.id, count: count)
    }

    private static func pseudo(seed: String, count: Int) -> [Float] {
        var h: UInt64 = 1469598103934665603
        for b in seed.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return (0..<count).map { i in
            h = h &* 6364136223846793005 &+ 1442695040888963407
            let noise = Float(h >> 40) / Float(1 << 24)
            let shape = 0.55 + 0.35 * sin(Float(i) * 0.21) * sin(Float(i) * 0.047 + 1)
            return min(max(shape * 0.7 + noise * 0.45, 0.12), 1)
        }
    }

    /// Lit le fichier audio et calcule le volume moyen de chaque tranche.
    fileprivate static func read(url: URL, count: Int) -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let reader = try? AVAssetReader(asset: asset),
              let audioTrack = asset.tracks(withMediaType: .audio).first else { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 4000,
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: settings)
        reader.add(output)
        guard reader.startReading() else { return nil }
        var samples: [Int16] = []
        while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Int16](repeating: 0, count: length / 2)
            chunk.withUnsafeMutableBytes { ptr in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: ptr.baseAddress!)
            }
            samples.append(contentsOf: chunk)
        }
        guard samples.count >= count else { return nil }
        let size = samples.count / count
        var result: [Float] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            var sum: Float = 0
            let slice = samples[(i * size)..<((i + 1) * size)]
            for s in slice { sum += abs(Float(s)) }
            result.append(sum / Float(size))
        }
        let peak = result.max() ?? 1
        return peak > 0 ? result.map { max($0 / peak, 0.08) } : nil
    }
}

// MARK: - Mises à jour de l'app (en un appui, avec SideStore)

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    struct Available: Equatable {
        let build: Int
        let version: String
        let notes: String
        let downloadURL: URL
    }

    @Published private(set) var available: Available?
    @Published private(set) var isChecking = false
    @Published private(set) var lastError: String?
    /// Alerte au lancement (une fois par nouvelle version).
    @Published var showPrompt = false

    private let sourceURL = URL(string: "https://github.com/kermiche78/mixtape/releases/latest/download/source.json")!
    private let fallbackIPA = URL(string: "https://github.com/kermiche78/mixtape/releases/latest/download/Mixtape.ipa")!

    var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }
    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    private init() {}

    func check(prompt: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        lastError = nil
        defer { isChecking = false }
        do {
            var request = URLRequest(url: sourceURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let app = (root["apps"] as? [[String: Any]])?.first,
                  let latest = (app["versions"] as? [[String: Any]])?.first,
                  let build = Int("\(latest["buildVersion"] ?? "")"),
                  let link = (latest["downloadURL"] as? String).flatMap(URL.init(string:)) else {
                lastError = "Réponse de GitHub illisible."
                return
            }
            if build > currentBuild {
                let found = Available(build: build, version: latest["version"] as? String ?? "1.\(build)",
                                      notes: latest["localizedDescription"] as? String ?? "", downloadURL: link)
                available = found
                let seen = UserDefaults.standard.integer(forKey: "updatePromptedBuild")
                if prompt, seen != build {
                    UserDefaults.standard.set(build, forKey: "updatePromptedBuild")
                    showPrompt = true
                }
            } else {
                available = nil
            }
        } catch {
            lastError = "Impossible de joindre GitHub."
        }
    }

    /// Ouvre SideStore directement sur l'installation de la nouvelle version.
    func install() {
        let ipa = available?.downloadURL ?? fallbackIPA
        var comps = URLComponents()
        comps.scheme = "sidestore"
        comps.host = "install"
        comps.queryItems = [URLQueryItem(name: "url", value: ipa.absoluteString)]
        guard let url = comps.url else { return }
        UIApplication.shared.open(url) { [fallbackIPA] ok in
            // SideStore absent : on ouvre le fichier dans Safari comme avant.
            if !ok { UIApplication.shared.open(fallbackIPA) }
        }
    }
}

/// Section « Mise à jour » des Réglages.
struct UpdateSection: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        Section {
            LabeledContent("Version installée", value: "\(updates.currentVersion) (build \(updates.currentBuild))")
            if let new = updates.available {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Version \(new.version) disponible").font(.headline)
                    if !new.notes.isEmpty {
                        Text(new.notes).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Button {
                    updates.install()
                } label: {
                    Label("Mettre à jour avec SideStore", systemImage: "arrow.down.app")
                        .fontWeight(.semibold)
                }
                .tint(Color.accentPink)
            } else {
                Button {
                    Task { await updates.check(prompt: false) }
                } label: {
                    HStack {
                        Text("Chercher une mise à jour")
                        Spacer()
                        if updates.isChecking { ProgressView() }
                    }
                }
                if let error = updates.lastError {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                } else if !updates.isChecking {
                    Text("Tu as la dernière version.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Mise à jour")
        } footer: {
            Text("« Mettre à jour » ouvre SideStore, qui installe tout seul la nouvelle version. iOS oblige à passer par SideStore pour signer l'app avec ton compte Apple.")
        }
    }
}
