import AVKit
import MediaPlayer
import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerModel
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false
    @State private var showParty = false
    @State private var annotating = false
    @State private var showClip = false
    @State private var showLyrics = false
    @State private var editingLyrics = false
    @AppStorage("lyricsTranslate") private var translateLyrics = true
    @AppStorage("manageMode") private var manageMode = false
    @ObservedObject private var lyricsStore = LyricsStore.shared
    @State private var showClipFullScreen = false
    @ObservedObject private var party = PartySession.shared

    var body: some View {
        let track = player.current
        GeometryReader { geo in
            // Taille de la pochette calculée sur la largeur de l'écran : rien ne peut déborder.
            let side = max(min(geo.size.width - 56, geo.size.height * 0.42), 120)
            VStack(spacing: 0) {
                Capsule()
                    .fill(.white.opacity(0.45))
                    .frame(width: 38, height: 5)
                    .padding(.top, 10)
                    .padding(.bottom, 14)

                PartyBanner().padding(.bottom, 8)

                // Paroles (comme sur Tidal) : bouton en haut à droite, pochette en vignette quand elles sont ouvertes.
                HStack(alignment: .top, spacing: 10) {
                    if showLyrics, let track {
                        ArtworkView(url: library.coverURL(track), cornerRadius: 6, placeholderSeed: track.albumKey)
                            .frame(width: 64, height: 64)
                            .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
                            .transition(.scale(scale: 0.4, anchor: .topLeading).combined(with: .opacity))
                    }
                    Spacer(minLength: 0)
                    if showLyrics, let track, let lyrics = lyricsStore.lyrics(for: track.id) {
                        if manageMode {
                            Button { editingLyrics = true } label: {
                                Image(systemName: "pencil")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(.white.opacity(0.12), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Modifier les paroles")
                            .sheet(isPresented: $editingLyrics) { LyricsEditorSheet(track: track) }
                        }
                        if lyrics.hasTranslation {
                            LyricsPill(title: "FR", on: translateLyrics) { translateLyrics.toggle() }
                                .accessibilityLabel("Traduction en français")
                        }
                    }
                }
                .padding(.bottom, showLyrics ? 4 : 10)

                if showLyrics, let track {
                    LyricsPanel(track: track)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                } else if showQueue {
                    QueuePanel()
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else if let track, showClip, library.hasClip(track), let clipURL = library.api?.clipURL(for: track) {
                    Spacer(minLength: 0)
                    // Clip vidéo à la place de la pochette (le son continue de venir du lecteur).
                    ClipPlayerView(clock: player.clock, url: clipURL, cover: library.coverURL(track))
                        .frame(width: side, height: side * 9 / 16)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(alignment: .topLeading) { clipChip("Pochette", icon: "photo") { showClip = false } }
                        .overlay(alignment: .bottomTrailing) {
                            Button { showClipFullScreen = true } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(.black.opacity(0.55), in: Circle())
                            }
                            .padding(8)
                            .accessibilityLabel("Clip en plein écran")
                        }
                        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
                        .frame(maxWidth: .infinity)
                        .frame(height: side)
                        .transition(.opacity)
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    AnimatedArtworkView(track: track, cornerRadius: 14, placeholderSeed: track?.albumKey ?? "")
                        .frame(width: side, height: side)
                        .overlay(alignment: .topLeading) {
                            if let track, library.hasClip(track) {
                                clipChip("Clip", icon: "play.rectangle.fill") { showClip = true }
                            }
                        }
                        .overlay(alignment: .bottom) {
                            if let track { AnnotationBubble(clock: player.clock, trackId: track.id) }
                        }
                        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
                        .scaleEffect(player.isPlaying ? 1 : 0.84)
                        .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)
                        .frame(maxWidth: .infinity)
                        .gesture(DragGesture(minimumDistance: 30).onEnded { g in
                            if g.translation.width < -60 { player.next() } else if g.translation.width > 60 { player.previous() }
                        })
                        .transition(.opacity)
                    Spacer(minLength: 0)
                }

                // Titre + artiste
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track?.title ?? "Pas de lecture")
                            .font(.title3.bold())
                            .lineLimit(1)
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
                            let producers = library.producers(for: track)
                            if !producers.isEmpty {
                                Text("Prod. \(joinNames(producers))")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.5))
                                    .lineLimit(1)
                            }
                        } else {
                            Text(" ").font(.body)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let track {
                        FavoriteButton(track: track, size: 17)
                            .frame(width: 34, height: 34)
                            .liquidGlass(in: Circle(), interactive: true)
                        TrackMenu(track: track, nowPlaying: true,
                                  onAnnotate: { annotating = true },
                                  onParty: { showParty = true })
                            .menuOrder(.fixed)
                            .tint(.white)
                            .frame(width: 34, height: 34)
                            .liquidGlass(in: Circle(), interactive: true)
                    }
                }
                .padding(.top, 24)

                LiveScrubber(clock: player.clock)
                    .padding(.top, 18)

                // Commandes : aléatoire et répéter de chaque côté, comme Apple Music.
                HStack(spacing: 0) {
                    modeButton("shuffle", label: "Aléatoire", on: player.shuffle) { player.toggleShuffle() }
                    controlButton("backward.fill", size: 32) { player.previous() }
                        .frame(maxWidth: .infinity)
                    Button { player.togglePlayPause() } label: {
                        Group {
                            if player.isBuffering {
                                ProgressView().controlSize(.large).tint(.white)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 50))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                        .frame(width: 80, height: 80)
                    }
                    .buttonStyle(PressableStyle())
                    .sensoryFeedback(.impact(weight: .medium), trigger: player.isPlaying)
                    .frame(maxWidth: .infinity)
                    controlButton("forward.fill", size: 32) { player.next() }
                        .frame(maxWidth: .infinity)
                    modeButton(player.repeatMode.icon, label: repeatLabel, on: player.repeatMode != .off) { player.cycleRepeat() }
                }
                .padding(.vertical, 12)

                if !showLyrics {
                    VolumeSlider()
                        .frame(height: 34)
                }

                // Façon Apple Music : trois icônes discrètes en bas, rien de plus.
                HStack {
                    bottomIcon("quote.bubble", label: "Paroles", on: showLyrics,
                               dimmed: track.map { lyricsStore.isMissing($0.id) } ?? true) {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                            showLyrics.toggle()
                            if showLyrics { showQueue = false }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    AirPlayButton()
                        .frame(width: 30, height: 30)
                        .frame(width: 48, height: 44)
                        .accessibilityLabel("AirPlay")
                        .frame(maxWidth: .infinity)
                    bottomIcon("list.bullet", label: "File d'attente", on: showQueue) {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            showQueue.toggle()
                            if showQueue { showLyrics = false }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.top, 14)
                .padding(.bottom, 6)
            }
            .padding(.horizontal, 28)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .foregroundStyle(.white)
        .background { BlurredBackdrop(url: library.coverURL(track)) }
        .overlay(alignment: .top) { SharePreparingBanner().padding(.top, 20) }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.hidden)
        .onChange(of: player.current == nil) { _, isEmpty in if isEmpty { dismiss() } }
        .sheet(isPresented: $showParty) { PartySheet() }
        .sheet(isPresented: $annotating) {
            if let track = player.current { AnnotationEditor(track: track, start: player.currentTime) }
        }
        .fullScreenCover(isPresented: $showClipFullScreen) { ClipFullScreen() }
        .task(id: track?.id) {
            if let track { await lyricsStore.load(track, api: library.api) }
        }
    }

    /// Petite pastille « Clip » / « Pochette » posée sur la pochette.
    private func clipChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.3)) { action() }
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.black.opacity(0.55), in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(10)
    }

    private var repeatLabel: String {
        switch player.repeatMode {
        case .off: return "Répéter : désactivé"
        case .all: return "Répéter : tout en boucle"
        case .one: return "Répéter : ce son en boucle"
        }
    }

    /// Aléatoire / Répéter : rose avec un petit point quand c'est activé.
    private func modeButton(_ icon: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Circle().frame(width: 4, height: 4).opacity(on ? 1 : 0)
            }
            .foregroundStyle(on ? Color.accentPink : .white.opacity(0.6))
            .frame(width: 40, height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.selection, trigger: icon + "\(on)")
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func controlButton(_ icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .frame(width: 64, height: 64)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.impact(weight: .light), trigger: player.current?.id)
    }

    /// Icône du bas : discrète, sur fond blanc quand elle est active (comme Apple Music).
    private func bottomIcon(_ icon: String, label: String, on: Bool, dimmed: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(on ? Color.black.opacity(0.8) : .white.opacity(dimmed ? 0.35 : 0.75))
                .frame(width: 48, height: 40)
                .background(on ? Color.white.opacity(0.85) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityLabel(label)
    }

    private func toggleButton(_ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(on ? Color.accentPink : .white.opacity(0.75))
                .frame(width: 44, height: 44)
                .liquidGlass(in: Circle(), interactive: true, tint: on ? .white.opacity(0.35) : nil)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: on)
    }
}

/// Bouton « lune » : arrêter la musique au bout d'un moment.
struct SleepTimerButton: View {
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        let active = player.sleepTimerEnd != nil || player.stopAtEndOfTrack
        Menu {
            if let end = player.sleepTimerEnd {
                Text("Arrêt à \(end.formatted(date: .omitted, time: .shortened))")
            } else if player.stopAtEndOfTrack {
                Text("Arrêt à la fin du morceau")
            }
            Button("15 minutes") { player.setSleepTimer(minutes: 15) }
            Button("30 minutes") { player.setSleepTimer(minutes: 30) }
            Button("45 minutes") { player.setSleepTimer(minutes: 45) }
            Button("1 heure") { player.setSleepTimer(minutes: 60) }
            Button("À la fin du morceau") { player.sleepAtEndOfTrack() }
            if active {
                Button("Désactiver la minuterie", role: .destructive) { player.setSleepTimer(minutes: nil) }
            }
        } label: {
            Image(systemName: active ? "moon.zzz.fill" : "moon.zzz")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(active ? Color.accentPink : .white.opacity(0.75))
                .frame(width: 44, height: 44)
                .liquidGlass(in: Circle(), interactive: true, tint: active ? .white.opacity(0.35) : nil)
        }
        .accessibilityLabel("Minuterie de mise en veille")
    }
}

private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.85 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Barre de progression qui grossit quand on la touche.
/// Barre de progression du lecteur : la seule partie qui suit la position en direct.
struct LiveScrubber: View {
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject var clock: PlaybackClock
    @ObservedObject private var notes = AnnotationStore.shared
    @AppStorage("showAnnotations") private var showAnnotations = true

    var body: some View {
        let markers = showAnnotations ? (player.current.map { notes.notes(for: $0.id).map(\.start) } ?? []) : []
        let passage = player.currentPassage.map { $0.start...$0.end }
        Scrubber(value: clock.currentTime, total: max(player.duration, 0.1), buffered: clock.bufferedTime, markers: markers,
                 highlight: passage) {
            player.seek(to: $0)
        }
    }
}

struct Scrubber: View {
    let value: Double
    let total: Double
    var buffered: Double = 0
    /// Repères des passages annotés.
    var markers: [Double] = []
    /// Passage préféré en cours, surligné en rose.
    var highlight: ClosedRange<Double>? = nil
    let onSeek: (Double) -> Void

    @State private var dragValue: Double?

    var body: some View {
        let shown = dragValue ?? value
        let progress = min(max(shown / total, 0), 1)
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    if let h = highlight {
                        let a = min(max(h.lowerBound / total, 0), 1), b = min(max(h.upperBound / total, 0), 1)
                        Capsule().fill(Color.accentPink.opacity(0.55))
                            .frame(width: max(geo.size.width * (b - a), 3))
                            .offset(x: geo.size.width * a)
                    }
                    Capsule().fill(.white.opacity(dragValue == nil ? 0.75 : 1))
                        .frame(width: geo.size.width * progress)
                    ForEach(Array(markers.enumerated()), id: \.offset) { _, m in
                        Capsule()
                            .fill(Color.accentPink)
                            .frame(width: 3, height: 13)
                            .offset(x: geo.size.width * min(max(m / total, 0), 1) - 1.5)
                    }
                }
                .frame(height: dragValue == nil ? 7 : 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            dragValue = min(max(g.location.x / max(geo.size.width, 1), 0), 1) * total
                        }
                        .onEnded { _ in
                            if let d = dragValue { onSeek(d) }
                            dragValue = nil
                        }
                )
                .animation(.easeOut(duration: 0.15), value: dragValue == nil)
            }
            .frame(height: 20)

            HStack {
                Text(formatTime(shown))
                Spacer()
                if let h = highlight {
                    Text("Passage \(formatTime(h.lowerBound)) → \(formatTime(h.upperBound))")
                        .foregroundStyle(Color.accentPink)
                    Spacer()
                }
                Text("-" + formatTime(max((highlight?.upperBound ?? total) - shown, 0)))
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(dragValue == nil ? 0.55 : 0.9))
        }
    }
}

/// « À suivre » dans le lecteur plein écran : réordonner en glissant, supprimer en balayant.
private struct QueuePanel: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let current = player.current {
                HStack(spacing: 12) {
                    ArtworkView(url: library.coverURL(current), cornerRadius: 6, placeholderSeed: current.albumKey)
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.title).font(.headline).lineLimit(1)
                        Text(current.displayArtist).font(.subheadline).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 10) {
                Text("À suivre").font(.headline)
                Spacer()
                queueToggle("shuffle", label: "Aléatoire", on: player.shuffle) { player.toggleShuffle() }
                queueToggle(player.repeatMode.icon, label: "Répéter", on: player.repeatMode != .off) { player.cycleRepeat() }
                if !player.upNext.isEmpty {
                    Button("Effacer") { withAnimation { player.clearUpNext() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .padding(.top, 6)
            if !player.upNext.isEmpty {
                Text("Maintiens un son pour le déplacer, balaie-le vers la gauche pour le retirer. Touche « Passage » ou « Entier » pour choisir ce qui joue.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            }

            if player.upNext.isEmpty {
                Text("Rien à suivre")
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(player.upNext.enumerated()), id: \.offset) { _, track in
                        Button { player.jump(to: track) } label: {
                            HStack(spacing: 12) {
                                ArtworkView(url: library.coverURL(track), cornerRadius: 5, placeholderSeed: track.albumKey)
                                    .frame(width: 42, height: 42)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title).lineLimit(1)
                                    Text(track.displayArtist).font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                passageTag(track)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(.white.opacity(0.12))
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    }
                    .onMove { player.moveUpNext(from: $0, to: $1) }
                    .onDelete { player.removeFromUpNext(at: $0) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                // Plus de mode « modifier » permanent : on maintient un son pour le déplacer,
                // on le balaie vers la gauche pour le retirer (comme Apple Music).
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Son avec un passage préféré : étiquette « Passage » / « Entier ». Un appui change pour cette écoute seulement.
    @ViewBuilder
    private func passageTag(_ track: Track) -> some View {
        if PassageStore.shared.passage(for: track.id) != nil {
            let usePassage = player.willPlayPassage(track)
            Button {
                withAnimation(.snappy) { player.setPassageOnce(!usePassage, for: track) }
            } label: {
                Text(usePassage ? "Passage" : "Entier")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(usePassage ? Color.white : .white.opacity(0.8))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(usePassage ? Color.accentPink : Color.white.opacity(0.15), in: Capsule())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: usePassage)
            .accessibilityLabel(usePassage ? "Joue le passage. Toucher pour le son entier" : "Joue le son entier. Toucher pour le passage")
        }
    }

    private func queueToggle(_ icon: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(on ? Color.black.opacity(0.8) : .white.opacity(0.8))
                .frame(width: 40, height: 32)
                .background(on ? Color.white.opacity(0.85) : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityLabel(label)
    }
}

/// Curseur de volume du système (le même que dans le centre de contrôle).
private struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        let low = UIImageView(image: UIImage(systemName: "speaker.fill"))
        let high = UIImageView(image: UIImage(systemName: "speaker.wave.3.fill"))
        [low, high].forEach {
            $0.tintColor = UIColor.white.withAlphaComponent(0.6)
            $0.contentMode = .scaleAspectFit
            $0.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview($0)
        }
        let volume = MPVolumeView()
        volume.showsVolumeSlider = true
        volume.showsRouteButton = false
        volume.tintColor = .white
        volume.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(volume)
        NSLayoutConstraint.activate([
            low.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            low.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            low.widthAnchor.constraint(equalToConstant: 14),
            high.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            high.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            high.widthAnchor.constraint(equalToConstant: 22),
            volume.leadingAnchor.constraint(equalTo: low.trailingAnchor, constant: 12),
            volume.trailingAnchor.constraint(equalTo: high.leadingAnchor, constant: -12),
            volume.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            volume.heightAnchor.constraint(equalToConstant: 30),
        ])
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    // Ne réclame jamais plus de largeur que celle proposée par l'écran.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 300, height: 34)
    }
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white.withAlphaComponent(0.75)
        view.activeTintColor = UIColor(Color.accentPink)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
