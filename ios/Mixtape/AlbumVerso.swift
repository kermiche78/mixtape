import SwiftUI

/// Autre image du dossier d'un album : le dos (tracklist), les crédits de prod…
struct AlbumImage: Decodable, Identifiable, Hashable {
    let index: Int
    let name: String
    let isBack: Bool
    var kind: String? = nil
    let version: Int
    var id: Int { index }

    var label: String {
        switch kind {
        case "credits": return "Crédits de production"
        case "playlist": return "Tracklist"
        case "cover": return "Autre pochette"
        default: return isBack ? "Verso" : "Image de l'album"
        }
    }
}

/// Une page du carrousel : la pochette, ou une image du verso.
private enum CoverPage: Hashable {
    case cover
    case extra(AlbumImage)

    var label: String {
        switch self {
        case .cover: return "Pochette"
        case .extra(let img): return img.label
        }
    }
}

/// Garde la liste des images de chaque album pour ne pas la redemander à chaque ouverture.
@MainActor
final class AlbumImagesCache {
    static let shared = AlbumImagesCache()
    private var byAlbum: [String: [AlbumImage]] = [:]

    func cached(_ albumID: String) -> [AlbumImage]? { byAlbum[albumID] }

    func load(album: Album, api: APIClient?) async -> [AlbumImage] {
        guard !album.isSingle, let api, let id = album.coverTrack?.id else { return [] }
        if let list = try? await api.albumImages(trackId: id) {
            byAlbum[album.id] = list
            return list
        }
        return byAlbum[album.id] ?? []
    }
}

/// Pochette de la page d'un album. S'il y a une tracklist (ou d'autres images) dans le dossier,
/// on glisse pour la voir, et un appui l'ouvre en grand.
struct AlbumCoverCarousel: View {
    @EnvironmentObject private var library: LibraryStore
    let album: Album
    var size: CGFloat = 270

    @State private var images: [AlbumImage] = []
    @State private var page = 0
    @State private var viewerStart: ViewerStart?

    private var pages: [CoverPage] { [.cover] + images.map { .extra($0) } }

    var body: some View {
        VStack(spacing: 12) {
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                    pageView(p)
                        .frame(width: size, height: size)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !images.isEmpty { viewerStart = ViewerStart(index: i) }
                        }
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if !images.isEmpty {
                    Text("\(page + 1) / \(pages.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }

            if !images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(0..<pages.count, id: \.self) { i in
                        Circle()
                            .fill(i == page ? Color.white : Color.white.opacity(0.35))
                            .frame(width: 6, height: 6)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: page)
                .accessibilityLabel("\(pages[min(page, pages.count - 1)].label), image \(page + 1) sur \(pages.count)")
            }
        }
        .task(id: album.coverTrack?.id) {
            if let cached = AlbumImagesCache.shared.cached(album.id) { images = cached }
            let fresh = await AlbumImagesCache.shared.load(album: album, api: library.api)
            if fresh != images {
                images = fresh
                if page >= pages.count { page = 0 }
            }
        }
        .fullScreenCover(item: $viewerStart) { start in
            AlbumImageViewer(urls: pages.map(url(for:)), labels: pages.map(\.label),
                             start: start.index, title: album.title)
        }
    }

    @ViewBuilder
    private func pageView(_ p: CoverPage) -> some View {
        switch p {
        case .cover:
            AnimatedArtworkView(track: album.coverTrack, cornerRadius: 10, placeholderSeed: album.id)
        case .extra:
            RemoteImage(url: url(for: p), contentMode: .fit)
                .frame(width: size, height: size)
                .background(Color(white: 0.1))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func url(for p: CoverPage) -> URL? {
        switch p {
        case .cover: return library.coverURL(album.coverTrack)
        case .extra(let img):
            guard let id = album.coverTrack?.id else { return nil }
            return library.api?.albumImageURL(trackId: id, image: img)
        }
    }
}

struct ViewerStart: Identifiable {
    let index: Int
    var id: Int { index }
}

/// Image chargée depuis le PC (avec le cache des pochettes, donc dispo hors ligne une fois vue).
struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fit
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: url) {
            guard let url else { return }
            image = await ImageLoader.shared.image(for: url)
        }
    }
}

/// Plein écran : on glisse entre la pochette et le verso, on zoome à deux doigts,
/// on tape deux fois pour zoomer, et on glisse vers le bas pour fermer.
struct AlbumImageViewer: View {
    @Environment(\.dismiss) private var dismiss
    let urls: [URL?]
    let labels: [String]
    let start: Int
    let title: String

    @State private var page = 0
    @State private var zoomed = false
    @State private var dragY: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.opacity(1 - min(abs(dragY) / 500, 0.6)).ignoresSafeArea()
            TabView(selection: $page) {
                ForEach(urls.indices, id: \.self) { i in
                    ZoomableImage(url: urls[i], zoomed: $zoomed).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .offset(y: dragY)
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { g in
                        guard !zoomed, abs(g.translation.height) > abs(g.translation.width) else { return }
                        dragY = max(0, g.translation.height)
                    }
                    .onEnded { g in
                        if !zoomed, g.translation.height > 120, abs(g.translation.height) > abs(g.translation.width) {
                            dismiss()
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragY = 0 }
                        }
                    }
            )
        }
        .overlay(alignment: .top) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(urls.count > 1 ? "\(labels[min(page, labels.count - 1)]) · \(page + 1) / \(urls.count)" : labels.first ?? "")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 36, height: 36)
                        .background(.white.opacity(0.15), in: Circle())
                }
                .accessibilityLabel("Fermer")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .opacity(1 - min(abs(dragY) / 200, 1))
        }
        .onAppear { page = start }
        .onChange(of: page) { _, _ in zoomed = false }
        .statusBarHidden()
    }
}

/// Image qu'on peut agrandir (pincer, double appui) et déplacer quand elle est agrandie.
private struct ZoomableImage: View {
    let url: URL?
    @Binding var zoomed: Bool
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            RemoteImage(url: url, contentMode: .fit)
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnifyGesture()
                        .onChanged { v in scale = min(max(lastScale * v.magnification, 1), 6) }
                        .onEnded { _ in
                            lastScale = scale
                            if scale <= 1.01 { reset() } else { zoomed = true }
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 5)
                        .onChanged { g in
                            guard scale > 1 else { return }
                            offset = CGSize(width: lastOffset.width + g.translation.width,
                                            height: lastOffset.height + g.translation.height)
                        }
                        .onEnded { _ in if scale > 1 { lastOffset = offset } },
                    including: scale > 1 ? .all : .subviews
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        if scale > 1 { reset() } else { scale = 2.5; lastScale = 2.5; zoomed = true }
                    }
                }
        }
        .onChange(of: zoomed) { _, z in if !z && scale != 1 { reset() } }
    }

    private func reset() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
        }
        zoomed = false
    }
}

/// « Dans le livret » : les images du dossier de l'album (crédits, tracklist, autres pochettes),
/// en cartes qu'on fait défiler. Un appui ouvre l'image en grand.
struct AlbumBookletSection: View {
    @EnvironmentObject private var library: LibraryStore
    let album: Album
    @State private var images: [AlbumImage] = []
    @State private var viewerStart: ViewerStart?

    private func url(_ img: AlbumImage) -> URL? {
        guard let id = album.coverTrack?.id else { return nil }
        return library.api?.albumImageURL(trackId: id, image: img)
    }

    var body: some View {
        Group {
            if !images.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Dans le livret").font(.title3.bold()).padding(.horizontal, 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(Array(images.enumerated()), id: \.element.index) { i, img in
                                Button { viewerStart = ViewerStart(index: i) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        RemoteImage(url: url(img), contentMode: .fit)
                                            .frame(width: 236, height: 150)
                                            .background(img.kind == "credits" ? Color(white: 0.96) : Color(white: 0.12))
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        Text(img.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    }
                                    .frame(width: 236, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
        }
        .task(id: album.coverTrack?.id) {
            if let cached = AlbumImagesCache.shared.cached(album.id) { images = cached }
            let fresh = await AlbumImagesCache.shared.load(album: album, api: library.api)
            if fresh != images { images = fresh }
        }
        .fullScreenCover(item: $viewerStart) { start in
            AlbumImageViewer(urls: images.map(url), labels: images.map(\.label), start: start.index, title: album.title)
        }
    }
}
