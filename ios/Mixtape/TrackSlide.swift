import SwiftUI

// MARK: - Animation de changement de son (grand lecteur)
//
// La pochette sort d'un côté pendant que la nouvelle arrive de l'autre, et suit le doigt quand on glisse.
// Le titre, l'artiste et le producteur se remplacent l'un après l'autre.

/// Une pochette posée à sa place dans la bande (0, 1, 2… vers la droite, négatif vers la gauche).
private struct CoverSlot: Identifiable {
    let id: Int
    var track: Track?
}

/// Dessine la bande de pochettes à une position donnée, recalculée à chaque image de l'animation.
private struct CoverStrip<Page: View>: View, Animatable {
    var position: CGFloat
    let slots: [CoverSlot]
    let side: CGFloat
    let travel: CGFloat
    let page: (CoverSlot) -> Page

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        ZStack {
            ForEach(slots) { slot in
                let u = CGFloat(slot.id) - position
                let away = min(abs(u), 1)
                let side1 = min(max(u, -1), 1)
                page(slot)
                    .frame(width: side, height: side)
                    .scaleEffect(1 - 0.17 * away)
                    .rotation3DEffect(.degrees(Double(-side1) * 24), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
                    .opacity(Double(1 - 0.45 * away))
                    .offset(x: u * travel)
            }
        }
        .frame(width: side, height: side)
    }
}

/// Pochette du grand lecteur : glisse quand le son change, et suit le doigt.
struct CoverCarousel<Page: View>: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let track: Track?
    private let side: CGFloat
    private let travel: CGFloat
    private let page: (Track?, Bool) -> Page

    @State private var slots: [CoverSlot]
    @State private var current = 0
    @State private var position: CGFloat = 0
    /// Change à chaque mouvement : seul le dernier fait le ménage à la fin.
    @State private var generation = 0
    @State private var settling = false

    private enum DragMode { case follow, blind, ignored }
    @State private var dragMode: DragMode?
    @GestureState private var touching = false

    /// `page` reçoit le son à dessiner et si c'est celui en cours de lecture.
    init(track: Track?, side: CGFloat, travel: CGFloat, @ViewBuilder page: @escaping (Track?, Bool) -> Page) {
        self.track = track
        self.side = side
        self.travel = max(travel, 1)
        self.page = page
        _slots = State(initialValue: [CoverSlot(id: 0, track: track)])
    }

    var body: some View {
        CoverStrip(position: position, slots: slots, side: side, travel: travel) { slot in
            // Le son en cours est relu en direct (pochette ou infos modifiées pendant la lecture).
            let live = slot.id == current && slot.track?.id == track?.id
            return page(live ? track : slot.track, live)
        }
        .contentShape(Rectangle())
        .gesture(drag)
        .onChange(of: track?.id) { _, _ in slideToCurrent() }
        .onChange(of: touching) { _, on in
            // Geste interrompu par iOS (appel, fermeture du lecteur…) : la pochette revient à sa place.
            guard !on else { return }
            DispatchQueue.main.async {
                if dragMode != nil { dragMode = nil; settle() }
            }
        }
        .task(id: track?.id) {
            // Pochettes voisines prêtes à l'avance.
            for next in [neighbour(forward: true), neighbour(forward: false)] {
                if let next, let url = library.coverURL(next) { _ = await ImageLoader.shared.image(for: url) }
            }
        }
    }

    // MARK: Changement de son

    private func slideToCurrent() {
        let target = current + (player.slideForward ? 1 : -1)
        slots.removeAll { $0.id == target }
        slots.append(CoverSlot(id: target, track: track))
        current = target
        move(to: target, spring: .spring(response: 0.52, dampingFraction: 0.84))
    }

    private func settle() {
        move(to: current, spring: .spring(response: 0.35, dampingFraction: 0.82))
    }

    private func move(to target: Int, spring: Animation) {
        generation += 1
        let mine = generation
        guard !reduceMotion else {
            position = CGFloat(target)
            slots.removeAll { $0.id != target }
            return
        }
        settling = true
        withAnimation(spring) {
            position = CGFloat(target)
        } completion: {
            guard mine == generation else { return }
            settling = false
            slots.removeAll { $0.id != current }
        }
    }

    // MARK: Au doigt

    /// Son voisin dans la file (nil quand on ne le connaît pas encore).
    private func neighbour(forward: Bool) -> Track? {
        let queue = player.queue
        guard !queue.isEmpty else { return nil }
        let i = player.index + (forward ? 1 : -1)
        if queue.indices.contains(i) { return queue[i] }
        guard player.repeatMode == .all, queue.count > 1 else { return nil }
        return forward ? queue.first : queue.last
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { g in
                let w = g.translation.width
                if dragMode == nil {
                    if abs(w) < abs(g.translation.height) {
                        dragMode = .ignored
                    } else {
                        // Pendant une animation, le geste compte mais la pochette ne saute pas sous le doigt.
                        dragMode = settling || reduceMotion ? .blind : .follow
                    }
                }
                guard dragMode == .follow else { return }
                // On retire les premiers points (reconnaissance du geste) pour partir sans à-coup.
                let moved = w > 0 ? max(w - 18, 0) : min(w + 18, 0)
                guard moved != 0 else { position = CGFloat(current); return }
                let forward = moved < 0
                let id = current + (forward ? 1 : -1)
                if let next = neighbour(forward: forward) {
                    if !slots.contains(where: { $0.id == id }) { slots.append(CoverSlot(id: id, track: next)) }
                    position = CGFloat(current) - moved / travel
                } else {
                    // Rien à montrer de ce côté : la pochette résiste.
                    position = CGFloat(current) - moved * 0.35 / travel
                }
            }
            .onEnded { g in
                let mode = dragMode
                dragMode = nil
                guard let mode, mode != .ignored else { return }
                let w = g.translation.width
                let predicted = g.predictedEndTranslation.width
                let flicked = abs(predicted) > 200 && (predicted < 0) == (w < 0) && abs(w) > 25
                guard abs(w) > 90 || flicked else {
                    if mode == .follow { settle() }
                    return
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                let before = player.current?.id
                if w < 0 { player.next() } else { player.previousTrack() }
                // Même son (début ou fin de la file) : la pochette revient à sa place.
                if player.current?.id == before, mode == .follow { settle() }
            }
    }
}

// MARK: - Titre, artiste, producteur

/// Les trois lignes sous la pochette, animées quand le son change.
struct TrackTitleBlock: View {
    @EnvironmentObject private var player: PlayerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let track: Track?
    @State private var old: Track?
    @State private var shown: Track?
    @State private var forward = true
    /// Numéro du changement en cours ; `phase` le rejoint pendant l'animation.
    @State private var generation = 0
    @State private var phase: Double = 0

    init(track: Track?) {
        self.track = track
        _shown = State(initialValue: track)
    }

    var body: some View {
        TrackTitleFrame(phase: phase, generation: generation, old: old,
                        new: shown?.id == track?.id ? track : shown, forward: forward)
            .onChange(of: track?.id) { _, _ in
                old = shown
                shown = track
                forward = player.slideForward
                generation += 1
                if reduceMotion {
                    phase = Double(generation)
                } else {
                    withAnimation(.linear(duration: TrackTitleFrame.length)) { phase = Double(generation) }
                }
            }
    }
}

private struct TrackTitleFrame: View, Animatable {
    /// Durée totale, en secondes.
    static let length: Double = 0.65

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerModel

    var phase: Double
    let generation: Int
    let old: Track?
    let new: Track?
    let forward: Bool

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            line(0, same: title(old) == title(new)) { track in
                Text(title(track)).font(.title3.bold())
            }
            line(1, same: subtitle(old) == subtitle(new)) { track in
                artistAndAlbum(track)
            }
            // La ligne reste réservée même sans producteur : rien ne saute d'un son à l'autre.
            line(2, same: producers(old) == producers(new)) { track in
                Text(producers(track))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    // MARK: Contenu

    private func title(_ track: Track?) -> String { track?.title ?? "Pas de lecture" }

    private func subtitle(_ track: Track?) -> String {
        guard let track else { return " " }
        return track.displayArtist + "—" + track.shownAlbum
    }

    private func producers(_ track: Track?) -> String {
        guard let track else { return " " }
        let names = library.producers(for: track)
        return names.isEmpty ? " " : "Prod. \(joinNames(names))"
    }

    @ViewBuilder
    private func artistAndAlbum(_ track: Track?) -> some View {
        if let track {
            // Touche l'artiste ou l'album pour ouvrir sa page.
            HStack(spacing: 5) {
                Button { player.navRequest = .artist(library.album(for: track)?.artist ?? track.artist) } label: {
                    Text(track.displayArtist).lineLimit(1)
                }
                .layoutPriority(1)
                Text("—")
                Button { player.navRequest = .album(track.albumKey) } label: {
                    Text(track.shownAlbum).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .font(.body)
            .foregroundStyle(.white.opacity(0.65))
        } else {
            Text(" ").font(.body)
        }
    }

    // MARK: Mouvement

    /// L'ancienne ligne s'efface en flou, la nouvelle arrive juste après ; chaque ligne part un peu après la précédente.
    private func line<Content: View>(_ n: Int, same: Bool, @ViewBuilder content: (Track?) -> Content) -> some View {
        let time = (phase - Double(generation - 1)) * Self.length
        let out: Double = min(max((time - Double(n) * 0.03) / 0.16, 0), 1)
        let raw: Double = min(max((time - 0.09 - Double(n) * 0.055) / 0.42, 0), 1)
        let into: Double = same ? 1 : 1 - pow(1 - raw, 3)
        let way: Double = forward ? 1 : -1
        return ZStack(alignment: .leading) {
            if !same, generation > 0, out < 1 {
                content(old)
                    .lineLimit(1)
                    .blur(radius: CGFloat(6 * out))
                    .opacity(1 - out)
                    .offset(x: CGFloat(-way * 34 * out))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            content(new)
                .lineLimit(1)
                .blur(radius: CGFloat(7 * (1 - into)))
                .opacity(into)
                .offset(x: CGFloat(way * 46 * (1 - into)))
        }
    }
}
